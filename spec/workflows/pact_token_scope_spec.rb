# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for add-pact-provider-verification (task 1.7, findings S2, S4, S5,
# S8). These parse ci.yml and cd.yml and assert where the broker tokens may
# appear and how they reach pact-cli.
RSpec.describe 'Pact broker token scope' do
  let(:workflows_dir) { File.expand_path('../../.github/workflows', __dir__) }
  let(:ci) { YAML.safe_load_file(File.join(workflows_dir, 'ci.yml'), aliases: true) }
  let(:cd) { YAML.safe_load_file(File.join(workflows_dir, 'cd.yml'), aliases: true) }
  let(:workflows) { { 'ci.yml' => ci, 'cd.yml' => cd } }
  let(:broker_jobs) do
    {
      'ci.yml' => %w[contract-publish],
      'cd.yml' => %w[can-i-deploy-stage can-i-deploy-prod record-stage record-prod record-restore]
    }
  end
  let(:no_checkout_jobs) { %w[can-i-deploy-stage can-i-deploy-prod record-stage record-prod record-restore] }
  let(:pact_jobs) do
    {
      'ci.yml' => %w[contract contract-publish],
      'cd.yml' => %w[can-i-deploy-stage can-i-deploy-prod record-stage record-prod record-restore]
    }
  end
  let(:write_token) { /secrets\.PACT_BROKER_TOKEN\b/ }

  def job(file, name)
    jobs = workflows.fetch(file).fetch('jobs')
    expect(jobs).to have_key(name), "#{file} has no #{name} job"
    jobs.fetch(name)
  end

  def steps(file, name)
    job(file, name).fetch('steps', [])
  end

  def environment_name(definition)
    env = definition['environment']
    env.is_a?(Hash) ? env['name'] : env
  end

  def each_pact_job(&block)
    pact_jobs.each { |file, names| names.each { |name| block.call(file, name, job(file, name)) } }
  end

  def pact_cli_steps
    workflows.flat_map do |_, workflow|
      workflow.fetch('jobs').values.flat_map { |j| j.fetch('steps', []) }
              .select { |s| s['run'].to_s.include?('pactfoundation/pact-cli') }
    end
  end

  it 'confines pact-broker and the read/write token to the privileged jobs',
     requirement: 'read-write-token-is-confined-to-the-pact-broker-environment',
     scenario: 'privileged-jobs-use-the-pact-broker-environment' do
    broker_jobs.each do |file, names|
      names.each do |name|
        definition = job(file, name)

        expect(environment_name(definition)).to eq('pact-broker'), "#{file} #{name}"
        expect(YAML.dump(definition)).to match(write_token), "#{file} #{name} does not use PACT_BROKER_TOKEN"
      end
    end
    workflows.each do |file, workflow|
      expect(YAML.dump(workflow['env'] || {})).not_to match(write_token), "#{file} workflow env"
      workflow.fetch('jobs').each do |name, definition|
        next if broker_jobs.fetch(file).include?(name)

        expect(environment_name(definition)).not_to eq('pact-broker'), "#{file} #{name}"
        expect(YAML.dump(definition)).not_to match(write_token), "#{file} #{name}"
      end
    end
  end

  it 'passes broker values to pact-cli by name and never puts secrets in run:',
     requirement: 'broker-token-is-passed-by-name',
     scenario: 'token-is-passed-by-name' do
    expect(pact_cli_steps).not_to be_empty
    pact_cli_steps.each do |step|
      run = step['run']

      expect(run).to match(/-e\s+PACT_BROKER_TOKEN(\s|\\|$)/)
      expect(run).to match(/-e\s+PACT_BROKER_BASE_URL(\s|\\|$)/)
      expect(run).not_to match(/-e\s+PACT_BROKER_(TOKEN|BASE_URL)=/)
    end
    workflows.each do |file, workflow|
      workflow.fetch('jobs').each do |name, definition|
        definition.fetch('steps', []).each do |s|
          expect(s['run'].to_s).not_to include('${{ secrets.'), "#{file} #{name}: #{s['name']}"
        end
      end
    end
  end

  it 'has no pull_request_target trigger',
     requirement: 'pact-jobs-run-only-trusted-code-and-inputs',
     scenario: 'no-pull-request-target-trigger' do
    expect(ci.fetch('on').keys).not_to include('pull_request_target')
  end

  it 'interpolates no expression into a pact-related run: script',
     requirement: 'pact-jobs-run-only-trusted-code-and-inputs',
     scenario: 'no-expressions-in-pact-run-scripts' do
    each_pact_job do |file, name, definition|
      definition.fetch('steps', []).each do |s|
        expect(s['run'].to_s).not_to include('${{'), "#{file} #{name}: #{s['name']}"
      end
    end
    restored = steps('cd.yml', 'restore-stage').find { |s| s['id'] == 'restored' }
    expect(restored).not_to be_nil, 'restore-stage has no step with id: restored'
    expect(restored['run'].to_s).not_to include('${{')
  end

  it 'exposes the broker token only to the step that uses it',
     requirement: 'pact-jobs-fail-closed-and-limit-token-exposure',
     scenario: 'token-exposure-is-limited-to-the-step-that-uses-it' do
    workflows.each do |file, workflow|
      expect((workflow['env'] || {}).keys).not_to include('PACT_BROKER_TOKEN'), "#{file} workflow env"
    end
    each_pact_job do |file, name, definition|
      expect((definition['env'] || {}).keys).not_to include('PACT_BROKER_TOKEN'), "#{file} #{name} job env"
      token_steps = definition.fetch('steps', []).select { |s| (s['env'] || {}).key?('PACT_BROKER_TOKEN') }
      expect(token_steps).not_to be_empty, "#{file} #{name} gives no step PACT_BROKER_TOKEN"
      token_steps.each do |s|
        expect(s['run'].to_s).to match(/pact-broker |rspec -t pact/), "#{file} #{name}: #{s['name']}"
      end
      definition.fetch('steps', []).each do |s|
        expect(s['run'].to_s).not_to match(/\bset\s+-[a-z]*x/), "#{file} #{name}: #{s['name']}"
      end
    end
    no_checkout_jobs.each do |name|
      checkouts = steps('cd.yml', name).select { |s| s['uses'].to_s.start_with?('actions/checkout') }
      expect(checkouts).to be_empty, "#{name} checks out the repository"
    end
    %w[contract contract-publish].each do |name|
      steps('ci.yml', name).select { |s| s['uses'].to_s.start_with?('actions/checkout') }.each do |s|
        expect((s['with'] || {})['persist-credentials']).to be(false), "#{name} checkout persists credentials"
      end
    end
  end
end
