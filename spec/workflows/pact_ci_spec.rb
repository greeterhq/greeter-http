# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for add-pact-provider-verification (task 1.5).
#
# These parse .github/workflows/ci.yml and assert the shape of the contract
# jobs. Job conditions are compared as normalized strings, as in
# cd_workflow_spec.rb, using the expressions fixed in design.md decision 4.
RSpec.describe 'CI contract jobs' do
  let(:ci) do
    YAML.safe_load_file(File.expand_path('../../.github/workflows/ci.yml', __dir__), aliases: true)
  end
  let(:jobs) { ci.fetch('jobs') }
  let(:verify_command) { 'bundle exec rspec -t pact spec/pact/consumers' }
  let(:main_push) { "github.event_name == 'push' && github.ref == 'refs/heads/main'" }
  let(:contract_if) { "github.event_name != 'repository_dispatch' && !(#{main_push})" }

  def job(name)
    expect(jobs).to have_key(name), "ci.yml has no #{name} job"
    jobs.fetch(name)
  end

  def verify_step(name)
    step = job(name).fetch('steps', []).find { |s| s['run'].to_s.include?(verify_command) }
    expect(step).not_to be_nil, "#{name} does not run #{verify_command}"
    step
  end

  # The environment the verification command sees: workflow, job, then step.
  def verify_env(name)
    [ci['env'], job(name)['env'], verify_step(name)['env']].compact.reduce({}, :merge)
  end

  def condition(raw)
    raw.to_s.gsub(/\$\{\{|\}\}/, '').gsub(/\s+/, ' ').strip
  end

  describe 'publishing' do
    it 'never publishes from the contract job',
       requirement: 'pact-sources-and-result-publishing',
       scenario: 'pull-request-run-does-not-publish' do
      expect(verify_env('contract')['PACT_PUBLISH_VERIFICATION_RESULTS'].to_s).to eq('false')
    end

    it 'publishes from contract-publish with the commit sha and branch',
       requirement: 'pact-sources-and-result-publishing',
       scenario: 'main-run-publishes' do
      env = verify_env('contract-publish')

      expect(env['PACT_PUBLISH_VERIFICATION_RESULTS'].to_s).to eq('true')
      expect(env['PACT_PROVIDER_VERSION'].to_s).to include('github.sha')
      expect(env['PACT_PROVIDER_BRANCH'].to_s).to include('github.ref_name')
      expect(env['PACT_BROKER_BASE_URL']).to eq('${{ vars.PACT_BROKER_BASE_URL }}')
    end
  end

  describe 'triggers' do
    it 'runs the contract job for pull requests, non-main pushes and manual dispatches',
       requirement: 'contract-jobs-in-ci',
       scenario: 'contract-job-triggers' do
      expect(ci.fetch('on').keys).to include('push', 'pull_request', 'workflow_dispatch')
      verify_step('contract')
      expect(condition(job('contract')['if'])).to eq(contract_if)
      expect(condition(job('contract-publish')['if'])).to eq(main_push)
    end

    it 'runs only contract-publish for a push to main',
       requirement: 'contract-jobs-in-ci',
       scenario: 'main-push-triggers-the-publishing-job' do
      verify_step('contract-publish')
      expect(condition(job('contract-publish')['if'])).to eq(main_push)
      expect(condition(job('contract')['if'])).to eq(contract_if)
    end
  end

  describe 'broker token' do
    it 'verifies pull requests with the read-only token and no environment',
       requirement: 'unprivileged-verification-uses-a-read-only-token',
       scenario: 'pull-request-job-has-no-read-write-token' do
      contract = job('contract')
      dumped = YAML.dump(contract)

      expect(contract).not_to have_key('environment')
      expect(dumped).to include('secrets.PACT_BROKER_READ_TOKEN')
      expect(dumped).not_to match(/secrets\.PACT_BROKER_TOKEN\b/)
    end
  end
end
