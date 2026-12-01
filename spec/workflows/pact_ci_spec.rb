# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'tmpdir'
require 'yaml'

# Red tests for add-pact-provider-verification (task 1.5), with the trigger
# examples rewritten and new examples added for verify-pacts-on-every-main-run
# (task 1.4).
#
# These parse .github/workflows/ci.yml and assert the shape of the contract
# jobs. Job conditions are compared as normalized strings, as in
# cd_workflow_spec.rb, using the expressions fixed in
# verify-pacts-on-every-main-run design.md decision D1.
RSpec.describe 'CI contract jobs' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:ci) do
    YAML.safe_load_file(File.join(repo_root, '.github/workflows/ci.yml'), aliases: true)
  end
  let(:jobs) { ci.fetch('jobs') }
  let(:verify_command) { 'bundle exec rspec -t pact spec/pact/consumers' }
  let(:main_run) do
    "github.ref == 'refs/heads/main' && (github.event_name == 'push' || " \
      "github.event_name == 'schedule' || github.event_name == 'workflow_dispatch')"
  end
  let(:contract_if) { "github.event_name != 'repository_dispatch' && !(#{main_run})" }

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
    it 'runs the contract job for pull requests, non-main pushes, tags and dispatches on other refs',
       requirement: 'contract-jobs-in-ci',
       scenario: 'contract-job-triggers' do
      expect(ci.fetch('on').keys).to include('push', 'pull_request', 'workflow_dispatch')
      verify_step('contract')
      expect(condition(job('contract')['if'])).to eq(contract_if)
      expect(condition(job('contract-publish')['if'])).to eq(main_run)
    end

    it 'runs only contract-publish for a push to main',
       requirement: 'contract-jobs-in-ci',
       scenario: 'main-push-triggers-the-publishing-job' do
      verify_step('contract-publish')
      expect(condition(job('contract-publish')['if'])).to eq(main_run)
      expect(condition(job('contract')['if'])).to eq(contract_if)
    end

    it 'runs only contract-publish for a workflow_dispatch on main',
       requirement: 'contract-jobs-in-ci',
       scenario: 'dispatch-on-main-triggers-the-publishing-job' do
      expect(ci.fetch('on').keys).to include('workflow_dispatch')
      verify_step('contract-publish')
      expect(condition(job('contract-publish')['if'])).to eq(main_run)
      expect(condition(job('contract')['if'])).to eq(contract_if)
    end

    it 'runs only contract-publish for the scheduled run',
       requirement: 'contract-jobs-in-ci',
       scenario: 'scheduled-run-triggers-the-publishing-job' do
      expect(ci.fetch('on').keys).to include('schedule')
      verify_step('contract-publish')
      expect(condition(job('contract-publish')['if'])).to eq(main_run)
      expect(condition(job('contract')['if'])).to eq(contract_if)
    end
  end

  describe 'pending failures' do
    let(:pending_fixture) { File.join(repo_root, 'spec/fixtures/pact-verifier-output/pending-failures.txt') }

    # Runs a job's verification step script the way GitHub's default run shell
    # does (bash -e, no pipefail), from the repo root, with a stub bundle on
    # PATH that prints the pending-failures fixture and exits with stub_exit.
    def run_verify_step(name, stub_exit:)
      Dir.mktmpdir do |dir|
        script = File.join(dir, 'step.sh')
        File.write(script, verify_step(name).fetch('run'))
        File.write(File.join(dir, 'bundle'), <<~SH)
          #!/usr/bin/env bash
          cat "$PENDING_FIXTURE"
          exit "$STUB_EXIT"
        SH
        File.chmod(0o755, File.join(dir, 'bundle'))
        env = { 'PATH' => "#{dir}:#{ENV.fetch('PATH')}", 'PENDING_FIXTURE' => pending_fixture,
                'STUB_EXIT' => stub_exit.to_s }
        out, _err, status = Open3.capture3(env, 'bash', '--noprofile', '--norc', '-e', script, chdir: repo_root)
        [out, status]
      end
    end

    it "keeps the verifier's exit code and warns about pending failures in both contract jobs",
       :aggregate_failures,
       requirement: 'contract-jobs-in-ci',
       scenario: 'verification-step-keeps-the-verifier-s-exit-code' do
      %w[contract contract-publish].each do |name|
        out, status = run_verify_step(name, stub_exit: 0)
        expect(status.exitstatus).to eq(0), "#{name}: verifier exit 0 should pass the step"
        expect(out.b.lines.grep(/\A::warning/n).size).to eq(2), "#{name}: expected two ::warning lines"

        _out, failed = run_verify_step(name, stub_exit: 1)
        expect(failed.exitstatus).not_to eq(0), "#{name}: verifier exit 1 should fail the step"
      end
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
