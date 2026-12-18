# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the add-slos change (capability: slo-load-gate).
#
# Parses .github/workflows/cd.yml and checks the k6 job and the jobs that wait
# for it. The run of k6 itself is proven by the first real release.
RSpec.describe 'CD k6 job' do
  let(:cd) { YAML.safe_load_file(File.expand_path('../../.github/workflows/cd.yml', __dir__), aliases: true) }
  let(:jobs) { cd.fetch('jobs') }
  let(:setup_sha) { 'c47136d33d365efbeb9ae7266908b5dcf98cdece' }
  let(:run_sha) { '54385d2a25c222a08b4a3aec6b653b8fb370a1ed' }
  let(:gated) { %w[can-i-deploy-prod deploy-prod announce-stage record-stage] }

  def job(name)
    expect(jobs).to have_key(name), "cd.yml has no #{name} job"
    jobs.fetch(name)
  end

  def needs(name)
    Array(job(name)['needs'])
  end

  def steps(name)
    job(name).fetch('steps', [])
  end

  def step_using(name, action)
    found = steps(name).find { |s| s['uses'].to_s.start_with?("#{action}@") }
    expect(found).not_to be_nil, "#{name} has no step using #{action}"
    found
  end

  def overrides?(name)
    job(name)['if'].to_s.match?(/always\(\)|failure\(\)|cancelled\(\)/)
  end

  it 'runs after deploy-stage and the gate, with the stage API URL taken from deploy-stage through env',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'k6-runs-after-the-gate-against-the-dev-stack' do
    url = '${{ needs.deploy-stage.outputs.api_url }}'
    check = steps('k6').find { |s| s['run'].to_s.include?('https://') }

    expect(needs('k6')).to include('resolve', 'deploy-stage', 'gate')
    expect(check).not_to be_nil, 'k6 has no step that checks the URL starts with https://'
    expect(check.fetch('env', {}).values).to include(url)
    expect(step_using('k6', 'grafana/run-k6-action').fetch('env', {})['GREETER_BASE_URL']).to eq(url)
    expect(step_using('k6', 'grafana/run-k6-action').dig('with', 'path')).to eq('perf/k6/slo.js')
  end

  it 'has deploy-stage expose the API URL from its smoke step as the job output api_url',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'deploy-dev-exposes-the-api-url' do
    smoke = steps('deploy-stage').find { |s| s['id'] == 'smoke' }

    expect(job('deploy-stage').fetch('outputs', {})['api_url']).to eq('${{ steps.smoke.outputs.api_url }}')
    expect(smoke).not_to be_nil, 'deploy-stage has no step with id: smoke'
    expect(smoke['run']).to include('output -raw api_endpoint').and include('api_url=').and include('GITHUB_OUTPUT')
    expect(smoke['run']).not_to include('ApiBaseUrl')
  end

  it 'fails the job on a breach: no continue-on-error on the job or its steps',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'a-breach-fails-the-job' do
    run = step_using('k6', 'grafana/run-k6-action')

    expect(job('k6')).not_to have_key('continue-on-error')
    expect(steps('k6').none? { |s| s.key?('continue-on-error') }).to be(true)
    expect(run).not_to have_key('if')
  end

  it 'is needed by can-i-deploy-prod, deploy-prod, announce-stage and record-stage, and restores stage on failure',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'breach-blocks-prod-announces-nothing-and-restores-dev' do
    gated.each do |name|
      expect(needs(name)).to include('k6'), "#{name} does not need k6"
      expect(overrides?(name)).to be(false), "#{name} runs even when k6 failed"
    end
    expect(needs('restore-stage')).to include('k6')
    expect(job('restore-stage')['if']).to include("needs.k6.result == 'failure'")
  end

  it 'lets prod ask for approval once the gate and the k6 job pass',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'a-passing-run-allows-prod-approval' do
    expect(needs('can-i-deploy-prod')).to include('gate', 'k6')
    expect(needs('deploy-prod')).to include('gate', 'k6', 'can-i-deploy-prod')
    expect(job('deploy-prod')['environment']).to eq('prod')
    expect(job('deploy-prod')).not_to have_key('if')
  end

  it 'pins both Grafana actions by commit',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'actions-are-pinned-by-commit' do
    grafana = steps('k6').map { |s| s['uses'].to_s }.grep(%r{\Agrafana/})

    expect(grafana).to contain_exactly("grafana/setup-k6-action@#{setup_sha}", "grafana/run-k6-action@#{run_sha}")
    expect(grafana).to all(match(/@\h{40}\z/))
  end

  it 'holds contents: read only and puts no event or needs expression in a run body',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'the-k6-job-holds-only-what-it-needs' do
    runs = steps('k6').filter_map { |s| s['run'] }.join("\n")

    expect(job('k6')['permissions']).to eq({ 'contents' => 'read' })
    expect(runs).not_to match(/\$\{\{[^}]*(needs\.|github\.event)/)
  end

  it 'pins k6 to 2.4.0 and turns off the usage report',
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'k6-is-pinned-and-sends-no-usage-report' do
    expect(step_using('k6', 'grafana/setup-k6-action').dig('with', 'k6-version')).to eq('2.4.0')
    expect(job('k6').fetch('env', {})['K6_NO_USAGE_REPORT']).to eq('true')
  end

  it "keeps no credentials in the k6 job's checkout",
     requirement: 'a-k6-job-gates-promotion-to-prod',
     scenario: 'the-k6-job-s-checkout-keeps-no-credentials' do
    checkouts = steps('k6').select { |s| s['uses'].to_s.start_with?('actions/checkout@') }

    expect(checkouts).not_to be_empty, 'the k6 job has no actions/checkout step'
    checkouts.each do |checkout|
      expect(checkout.dig('with', 'persist-credentials')).to be(false)
    end
  end
end
