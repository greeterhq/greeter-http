# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the add-slos change (capability: slo-report).
#
# Parses .github/workflows/slo-report.yml. YAML 1.1 reads the key `on` as true,
# so the triggers are looked up under either.
RSpec.describe 'slo-report workflow' do
  let(:path) { File.expand_path('../../.github/workflows/slo-report.yml', __dir__) }
  let(:text) { File.read(path) }
  let(:workflow) { YAML.safe_load(text, aliases: true) }

  def loaded
    expect(File).to exist(path), '.github/workflows/slo-report.yml does not exist yet'
    workflow
  end

  def job
    jobs = loaded.fetch('jobs')
    expect(jobs.size).to eq(1)
    jobs.values.first
  end

  def step_using(action)
    found = job.fetch('steps').find { |s| s['uses'].to_s.start_with?("#{action}@") }
    expect(found).not_to be_nil, "the job has no step using #{action}"
    found
  end

  it 'runs weekly and on manual dispatch, and on nothing else',
     requirement: 'a-weekly-workflow-runs-the-report-with-read-only-oidc',
     scenario: 'triggers' do
    triggers = loaded['on'] || loaded[true]

    expect(triggers.keys).to contain_exactly('schedule', 'workflow_dispatch')
    expect(triggers['schedule'].map { |s| s['cron'] }).to all(match(/\A\S+ \S+ \S+ \S+ [0-6]\z/))
  end

  it 'has exactly id-token: write and contents: read, no environment and no secret',
     requirement: 'a-weekly-workflow-runs-the-report-with-read-only-oidc',
     scenario: 'read-only-permissions-and-no-environment' do
    expect(job['permissions']).to eq({ 'id-token' => 'write', 'contents' => 'read' })
    expect(job).not_to have_key('environment')
    expect(loaded['permissions']).to eq({})
    expect(text).not_to include('secrets.')
  end

  it 'uploads tmp/slo-report.json as the artifact slo-report only after bin/slo-report succeeded',
     requirement: 'a-weekly-workflow-runs-the-report-with-read-only-oidc',
     scenario: 'the-artifact-is-uploaded' do
    steps = job.fetch('steps')
    run_index = steps.index { |s| s['run'].to_s.include?('bin/slo-report') }
    upload = step_using('actions/upload-artifact')

    expect(run_index).not_to be_nil, 'the job does not run bin/slo-report'
    expect(steps.index(upload)).to be > run_index
    expect(upload['with']).to include('name' => 'slo-report', 'path' => 'tmp/slo-report.json')
    expect(upload).not_to have_key('if')
  end

  it 'pins every action by a 40-character commit and takes the role and the stack from variables',
     requirement: 'a-weekly-workflow-runs-the-report-with-read-only-oidc',
     scenario: 'every-action-is-pinned-by-commit' do
    uses = job.fetch('steps').filter_map { |s| s['uses'] }
    credentials = step_using('aws-actions/configure-aws-credentials')
    report = job.fetch('steps').find { |s| s['run'].to_s.include?('bin/slo-report') }
    env = job.fetch('env', {}).merge(report.fetch('env', {}))

    expect(uses).not_to be_empty
    expect(uses).to all(match(%r{\A[\w.-]+/[\w./-]+@\h{40}\z}))
    expect(credentials.dig('with', 'role-to-assume')).to eq('${{ vars.AWS_SLO_REPORT_ROLE_ARN }}')
    expect(env).to include('SLO_STACK_NAME' => '${{ vars.PROD_STACK_NAME }}', 'SLO_API_ID' => '${{ vars.PROD_API_ID }}')
  end

  it "keeps no credentials in the report job's checkout",
     requirement: 'a-weekly-workflow-runs-the-report-with-read-only-oidc',
     scenario: 'the-report-job-s-checkout-keeps-no-credentials' do
    checkouts = job.fetch('steps').select { |s| s['uses'].to_s.start_with?('actions/checkout@') }

    expect(checkouts).not_to be_empty, 'the job has no actions/checkout step'
    checkouts.each do |checkout|
      expect(checkout.dig('with', 'persist-credentials')).to be(false)
    end
  end

  it 'takes the Ruby version from .ruby-version',
     requirement: 'a-weekly-workflow-runs-the-report-with-read-only-oidc',
     scenario: 'ruby-comes-from-ruby-version' do
    setup = step_using('ruby/setup-ruby')

    expect(setup.fetch('with', {})).not_to have_key('ruby-version')
    expect(File).to exist(File.expand_path('../../.ruby-version', __dir__))
  end
end
