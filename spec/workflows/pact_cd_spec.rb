# frozen_string_literal: true

require 'spec_helper'
require 'yaml'
require 'open3'
require 'tmpdir'

# Red tests for add-pact-provider-verification (tasks 1.6 and 1.8).
#
# These parse .github/workflows/cd.yml (and ci.yml for the image pin) and
# assert the can-i-deploy and record-deployment jobs. The restore step's
# script is run for real, with a fake `gh`, to check its validation.
RSpec.describe 'CD pact broker jobs' do
  let(:workflows_dir) { File.expand_path('../../.github/workflows', __dir__) }
  let(:cd) { YAML.safe_load_file(File.join(workflows_dir, 'cd.yml'), aliases: true) }
  let(:ci) { YAML.safe_load_file(File.join(workflows_dir, 'ci.yml'), aliases: true) }
  let(:jobs) { cd.fetch('jobs') }
  let(:resolve_sha) { '${{ needs.resolve.outputs.sha }}' }
  let(:restored_sha) { '${{ needs.restore-stage.outputs.restored_sha }}' }
  let(:record_restore_if) { "always() && needs.restore-stage.outputs.restored_sha != ''" }
  let(:pact_jobs) do
    {
      cd => %w[can-i-deploy-stage can-i-deploy-prod record-stage record-prod record-restore],
      ci => %w[contract contract-publish]
    }
  end

  def job(name, workflow = cd)
    expect(workflow.fetch('jobs')).to have_key(name), "workflow has no #{name} job"
    workflow.fetch('jobs').fetch(name)
  end

  def needs(name)
    Array(job(name)['needs'])
  end

  def needs_closure(name, seen = [])
    needs(name).each do |dep|
      next if seen.include?(dep)

      seen << dep
      needs_closure(dep, seen) if jobs.key?(dep)
    end
    seen
  end

  def steps(name)
    job(name).fetch('steps', [])
  end

  def pact_step(name, command)
    step = steps(name).find { |s| s['run'].to_s.include?("pact-broker #{command}") }
    expect(step).not_to be_nil, "#{name} does not run pact-broker #{command}"
    step
  end

  def env_values(step)
    (step['env'] || {}).values.map(&:to_s)
  end

  def overrides_failed_needs?(name)
    job(name)['if'].to_s.match?(/always\(\)|failure\(\)|cancelled\(\)/)
  end

  def condition(raw)
    raw.to_s.gsub(/\$\{\{|\}\}/, '').gsub(/\s+/, ' ').strip
  end

  describe 'can-i-deploy' do
    it 'checks stage before stage is deployed, so a "no" deploys nothing',
       requirement: 'broker-gates-deployment',
       scenario: 'stage-can-i-deploy-says-no' do
      step = pact_step('can-i-deploy-stage', 'can-i-deploy')

      expect(needs('can-i-deploy-stage')).to include('resolve')
      expect(step['run']).to include('--pacticipant greeter-http', '--version', '--to-environment stage',
                                     '--retry-while-unknown 6', '--retry-interval 10')
      expect(env_values(step)).to include(resolve_sha)
      expect(needs('deploy-stage')).to include('can-i-deploy-stage')
      expect(overrides_failed_needs?('deploy-stage')).to be(false)
      expect(needs_closure('deploy-prod')).to include('can-i-deploy-stage')
    end

    it 'checks prod before the prod job, so a "no" requests no approval',
       requirement: 'broker-gates-deployment',
       scenario: 'prod-can-i-deploy-says-no' do
      step = pact_step('can-i-deploy-prod', 'can-i-deploy')

      expect(needs('can-i-deploy-prod')).to include('resolve', 'gate', 'k6')
      expect(step['run']).to include('--pacticipant greeter-http', '--version', '--to-environment prod')
      expect(env_values(step)).to include(resolve_sha)
      expect(needs('deploy-prod')).to include('can-i-deploy-prod')
      expect(overrides_failed_needs?('deploy-prod')).to be(false)
      expect(jobs.select { |_, j| j['environment'] == 'prod' }.keys).to eq(['deploy-prod'])
    end

    it 'does not check prod, ask for approval or deploy when the k6 job failed',
       requirement: 'broker-gates-deployment',
       scenario: 'prod-can-i-deploy-waits-for-the-slo-load-test' do
      expect(needs('can-i-deploy-prod')).to include('k6')
      expect(overrides_failed_needs?('can-i-deploy-prod')).to be(false)
      expect(needs_closure('deploy-prod')).to include('k6', 'can-i-deploy-prod')
      expect(overrides_failed_needs?('deploy-prod')).to be(false)
    end
  end

  describe 'record-deployment for stage and prod' do
    it 'records the release in stage once the gate passes',
       requirement: 'broker-records-stage-and-prod-deployments',
       scenario: 'gate-passes' do
      step = pact_step('record-stage', 'record-deployment')

      expect(needs('record-stage')).to include('resolve', 'gate', 'k6')
      expect(overrides_failed_needs?('record-stage')).to be(false)
      expect(step['run']).to include('--pacticipant greeter-http', '--version', '--environment stage')
      expect(env_values(step)).to include(resolve_sha)
    end

    it 'records nothing in stage when the gate passed and the k6 job failed',
       requirement: 'broker-records-stage-and-prod-deployments',
       scenario: 'slo-load-test-fails' do
      expect(needs('record-stage')).to include('gate', 'k6')
      expect(overrides_failed_needs?('record-stage')).to be(false)
      expect(job('record-stage')).not_to have_key('continue-on-error')
    end

    it 'records the release in prod after the prod deployment and smoke',
       requirement: 'broker-records-stage-and-prod-deployments',
       scenario: 'prod-smoke-passes' do
      step = pact_step('record-prod', 'record-deployment')

      expect(needs('record-prod')).to include('resolve', 'deploy-prod')
      expect(step['run']).to include('--pacticipant greeter-http', '--version', '--environment prod')
      expect(env_values(step)).to include(resolve_sha)
      expect(steps('deploy-prod').filter_map { |s| s['run'] }.join("\n")).to include('bin/smoke')
    end

    it 'records nothing for prod when the prod smoke fails',
       requirement: 'broker-records-stage-and-prod-deployments',
       scenario: 'prod-smoke-fails' do
      expect(needs('record-prod')).to include('deploy-prod')
      expect(overrides_failed_needs?('record-prod')).to be(false)
      expect(job('record-prod')).not_to have_key('continue-on-error')
      expect(job('deploy-prod')).not_to have_key('continue-on-error')
      expect(steps('deploy-prod').none? { |s| s.key?('continue-on-error') }).to be(true)
      # No automatic roll-back: the runbook gives the prod roll-back with Terraform.
      rollback = steps('deploy-prod').select { |s| s['run'].to_s.include?('infra/rollback.sh') }
      expect(rollback).to eq([]), 'deploy-prod still calls infra/rollback.sh'
    end
  end

  describe 'record-deployment for a restored stage' do
    def restored_index
      idx = steps('restore-stage').index { |s| s['id'] == 'restored' }
      expect(idx).not_to be_nil, 'restore-stage has no step with id: restored'
      idx
    end

    it 'records the restored sha in stage even though restore-stage fails the run',
       requirement: 'broker-records-the-restored-dev-version',
       scenario: 'dev-restored-after-a-failed-gate' do
      smoke = steps('restore-stage').index { |s| s['run'].to_s.include?('bin/smoke') }
      step = pact_step('record-restore', 'record-deployment')

      expect(job('restore-stage').fetch('outputs', {})['restored_sha']).to eq('${{ steps.restored.outputs.sha }}')
      expect(restored_index).to be > smoke
      expect(restored_index).to be < steps('restore-stage').size - 1
      expect(needs('record-restore')).to include('restore-stage')
      expect(condition(job('record-restore')['if'])).to eq(record_restore_if)
      expect(step['run']).to include('--pacticipant greeter-http', '--version', '--environment stage')
      expect(env_values(step)).to include(restored_sha)
    end

    it 'records the restored sha in stage when restore-stage ran because the k6 job failed',
       requirement: 'broker-records-the-restored-dev-version',
       scenario: 'dev-restored-after-a-failed-slo-load-test' do
      step = pact_step('record-restore', 'record-deployment')

      expect(needs('restore-stage')).to include('k6')
      expect(condition(job('restore-stage')['if'])).to include("needs.k6.result == 'failure'")
      expect(needs('record-restore')).to include('restore-stage')
      expect(condition(job('record-restore')['if'])).to eq(record_restore_if)
      expect(env_values(step)).to include(restored_sha)
    end

    it 'records nothing when restore-stage was skipped or failed before the restored step',
       requirement: 'broker-records-the-restored-dev-version',
       scenario: 'restore-did-not-happen' do
      restored = steps('restore-stage')[restored_index]

      expect(condition(job('record-restore')['if'])).to eq(record_restore_if)
      expect(restored).not_to have_key('if') # skipped after any earlier failure, so the output stays empty
      expect(steps('restore-stage').first(restored_index).none? { |s| s.key?('continue-on-error') }).to be(true)
    end
  end

  describe 'restored step validation' do
    let(:good_sha) { 'a' * 40 }

    # Runs the restored step's script as GitHub would (bash -eo pipefail), with a
    # fake gh on PATH. Returns [status, gh calls, GITHUB_OUTPUT contents].
    def run_restored(tag:, gh_prints:)
      step = steps('restore-stage').find { |s| s['id'] == 'restored' }
      expect(step).not_to be_nil, 'restore-stage has no step with id: restored'

      Dir.mktmpdir do |dir|
        script = File.join(dir, 'step.sh')
        File.write(script, step.fetch('run'))
        env = fake_gh_env(dir, tag: tag, gh_prints: gh_prints)
        _out, _err, status = Open3.capture3(env, 'bash', '--noprofile', '--norc', '-eo', 'pipefail', script)
        [status, read_if_present(env['GH_CALLS']), read_if_present(env['GITHUB_OUTPUT'])]
      end
    end

    # A fake gh that logs its arguments to $GH_CALLS and prints $FAKE_SHA.
    def fake_gh_env(dir, tag:, gh_prints:)
      File.write(File.join(dir, 'gh'), <<~'SH')
        #!/usr/bin/env bash
        echo "$*" >> "$GH_CALLS"
        printf '%s\n' "$FAKE_SHA"
      SH
      File.chmod(0o755, File.join(dir, 'gh'))
      {
        'PATH' => "#{dir}:#{ENV.fetch('PATH')}",
        'GH_CALLS' => File.join(dir, 'calls'),
        'FAKE_SHA' => gh_prints,
        'GOOD_TAG' => tag,
        'GH_TOKEN' => 'fake',
        'GITHUB_REPOSITORY' => 'greeterhq/greeter-http',
        'GITHUB_OUTPUT' => File.join(dir, 'output')
      }
    end

    def read_if_present(path)
      File.exist?(path) ? File.read(path) : ''
    end

    it 'checks the tag before gh api and the returned sha before writing restored_sha',
       requirement: 'pact-jobs-run-only-trusted-code-and-inputs',
       scenario: 'restore-tag-and-sha-are-validated' do
      status, calls, output = run_restored(tag: 'v1.2', gh_prints: good_sha)
      expect(status).not_to be_success
      expect(calls).to be_empty
      expect(output).not_to include('sha=')

      status, calls, output = run_restored(tag: 'v1.2.3', gh_prints: 'not-a-sha')
      expect(status).not_to be_success
      expect(calls).to include('commits/v1.2.3')
      expect(output).not_to include('sha=')

      status, _calls, output = run_restored(tag: 'v1.2.3', gh_prints: good_sha)
      expect(status).to be_success
      expect(output).to include("sha=#{good_sha}")
    end
  end

  describe 'fail-closed pact jobs' do
    it 'pins pact-cli by sha256 digest everywhere',
       requirement: 'pact-jobs-fail-closed-and-limit-token-exposure',
       scenario: 'pact-cli-image-pinned-by-digest' do
      references = [cd, ci].flat_map { |w| YAML.dump(w).scan(%r{pactfoundation/pact-cli\S*}) }

      expect(references).not_to be_empty
      expect(references).to all(match(%r{\Apactfoundation/pact-cli@sha256:[0-9a-f]{64}}))
    end

    it 'never lets a pact step swallow a failure',
       requirement: 'pact-jobs-fail-closed-and-limit-token-exposure',
       scenario: 'no-pact-step-ignores-failure' do
      pact_jobs.each do |workflow, names|
        names.each do |name|
          definition = job(name, workflow)

          expect(definition).not_to have_key('continue-on-error'), name
          definition.fetch('steps', []).each do |s|
            expect(s).not_to have_key('continue-on-error'), "#{name}: #{s['name']}"
            expect(s['run'].to_s).not_to match(/\|\|\s*(true|:)(\s|$)/), "#{name}: #{s['name']}"
          end
        end
      end
    end
  end
end
