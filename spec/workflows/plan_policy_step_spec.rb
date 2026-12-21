# frozen_string_literal: true

require 'spec_helper'
require 'base64'
require 'json'
require_relative '../support/plan_workflow'
require_relative '../support/plan_step_runner'
require_relative '../support/policy_step_runner'

# Red tests for the policy-on-pull-request change (capability:
# plan-on-pull-request), requirement "Each plan job checks the plan against the
# base policies before the gate".
#
# Static reads of the install step and the policy step of each plan job, and
# sealed runs of the policy step and the gate step with a stubbed conftest at
# $RUNNER_TEMP/conftest/conftest and a stubbed bin/tf-plan-check. See
# spec/support/policy_step_runner.rb. Nothing reaches AWS or GitHub.
RSpec.describe 'Plan policy step' do
  include PlanWorkflow
  include PlanWorkflow::Steps
  include PlanStepRunner
  include PolicyStepRunner

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:environments) { %w[stage prod] }

  let(:plan_report) { "plan-check: import 0, add 0, change 0, destroy 0\nplan-digest: #{'1' * 64}" }
  let(:kms_denial) { 'log-group-kms-key: module.api.aws_cloudwatch_log_group.access' }
  let(:retention_denial) { 'log-group-retention: module.api.aws_cloudwatch_log_group.access' }
  let(:deletion_denial) { 'dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this' }
  let(:denial_lines) { ["policy: #{deletion_denial}", "policy: #{kms_denial}"] }
  let(:blocked_line) do
    'module.counter.aws_dynamodb_table.this: delete of aws_dynamodb_table needs the label allow-stateful-destroy'
  end

  def policy_failure(environment) = "::error::the policy check of #{environment} failed; the job summary says why\n"

  describe 'requirement: each plan job checks the plan against the base policies before the gate' do
    it 'installs conftest with bin/install-conftest of the base checkout, after Terraform and before credentials',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'the-install-step-runs-the-script-of-the-base-checkout' do
      environments.each do |environment|
        steps = plan_steps(environment)
        index = install_index(steps)
        step = steps[index]

        expect(steps.count { |candidate| candidate['name'] == PolicyStepRunner::INSTALL_NAME }).to eq(1), environment
        expect(step['run'].to_s.strip).to eq('bin/install-conftest')
        expect(step.keys & %w[uses env working-directory]).to eq([])
        expect(step['run']).not_to include('${{')
        expect(index).to be > uses_index(steps, 'sets up Terraform', 'hashicorp/setup-terraform')
        expect(index).to be < credentials_index(steps)
        expect(steps.first(index).filter_map { |earlier| earlier['run'] }.grep(/conftest/)).to eq([])
      end
    end

    it 'runs the policy step once, after the plan and before the approval lookup, with no env or working-directory',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'the-policy-step-runs-after-the-plan-and-before-the-approval-lookup' do
      environments.each do |environment|
        steps = plan_steps(environment)
        index = policy_index(steps)
        step = steps[index]

        expect(steps.count { |candidate| candidate['name'] == PolicyStepRunner::POLICY_NAME }).to eq(1), environment
        expect(index).to be > plan_index(steps)
        expect(index).to be < approval_index(steps)
        expect(index).to be < gate_index(steps)
        expect(step.keys & %w[continue-on-error working-directory env]).to eq([])
        expect(step['run']).not_to include('${{')
        expect(condition(step['if'])).to eq(condition(steps[plan_index(steps)]['if']))
        expect(steps[gate_index(steps)]['env'].keys).to eq(['APPROVED'])
      end
    end

    it 'runs conftest on the plan JSON with the policies of the base checkout and nothing under pr/',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'the-policies-come-from-the-base-checkout-only' do
      environments.each do |environment|
        result = policy_run(environment, conftest: { exit: 0 })
        workspace = result[:workspace]

        expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
        expect(result[:conftest_args]).to eq(['test', '--policy', "#{workspace}/policy/plan", '--output', 'json',
                                              "#{workspace}/tmp/plan-#{environment}.json"])
        expect(result[:conftest_args].grep(%r{pr/})).to eq([])
        bodies = plan_steps(environment).filter_map { |step| step['run'] }
        expect(bodies.grep(%r{pr/(?:policy|bin)})).to eq([])
      end
    end

    it 'gives conftest exactly PATH, HOME and XDG_DATA_HOME, the last two one new empty directory',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'conftest-runs-with-only-path-home-and-xdg-data-home-set' do
      outer = { 'GH_TOKEN' => 'fake-token', 'AWS_ACCESS_KEY_ID' => 'fake-key', 'AWS_SESSION_TOKEN' => 'fake-session' }
      environments.each do |environment|
        steps = plan_steps(environment)
        result = policy_run(environment, conftest: { exit: 0 }, env: outer)
        logged = result[:conftest_env]

        expect(logged).not_to be_nil, "#{environment}: conftest did not run: #{result[:output]}"
        expect(logged.keys - %w[PWD SHLVL _]).to contain_exactly('PATH', 'HOME', 'XDG_DATA_HOME')
        expect(logged['HOME']).to eq(logged['XDG_DATA_HOME'])
        expect(logged['HOME']).not_to eq(result[:step_home])
        expect(logged['HOME']).not_to eq(result[:workspace])
        expect(result[:conftest_home_listing]).to eq('')
        expect(result[:conftest_home_removed]).to be(true)
        expect(result[:decoy_ran]).to be(false)
        body = joined_run(steps[policy_index(steps)])
        expect(body).to match(%r{env -i PATH=\S+ HOME=\S+ XDG_DATA_HOME=\S+ "?\$\{?RUNNER_TEMP\}?/conftest/conftest})
        expect(body).to include('mktemp -d')
      end
    end

    it 'sends conftest stdout and stderr only to files and prints nothing',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'conftest-output-goes-only-to-files' do
      stdout = conftest_json(deletion_denial, filename: 'MARKER-STDOUT-7K2')
      environments.each do |environment|
        result = policy_run(environment, conftest: { exit: 1, stdout: stdout, stderr: "MARKER-STDERR-4Q9\n" })

        expect(result[:policy_json]).to include('MARKER-STDOUT-7K2')
        expect(result[:policy_err]).to include('MARKER-STDERR-4Q9')
        expect(result[:output]).to eq('')
        [result[:output], result[:summary], result[:policy_text].to_s].each do |text|
          expect(text).not_to include('MARKER-STDOUT-7K2', 'MARKER-STDERR-4Q9')
        end
      end
    end

    it 'writes each matching denial once, sorted, as a policy line, and exits 0 without printing',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'a-denial-is-written-as-policy-lines' do
      messages = [kms_denial, deletion_denial, kms_denial, '::error::forged',
                  "iam-wildcard-resource: module.a.aws_iam_policy.b\n#{retention_denial}",
                  "log-group-kms-key: #{'a' * 282}"]
      expect(messages.last.length).to eq(301)
      environments.each do |environment|
        result = policy_run(environment, conftest: { exit: 1, stdout: conftest_json(*messages) })

        expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
        expect(result[:output]).to eq('')
        expect(result[:policy_text].to_s.lines.map(&:chomp)).to eq(denial_lines)
      end
    end

    it 'writes policy: error and exits 0 when conftest could not give a denial',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'a-conftest-error-is-written-as-policy-error' do
      cases = {
        'exit 2 and no JSON' => { exit: 2 },
        'exit 2 and JSON with a denial' => { exit: 2, stdout: conftest_json(deletion_denial) },
        'exit 1 and output that is not JSON' => { exit: 1, stdout: 'not json' },
        'exit 1 and JSON with no failure' => { exit: 1, stdout: '[{"filename":"plan.json","successes":1}]' },
        'exit 1 and a failure that does not match' => { exit: 1, stdout: conftest_json('Something Else: x') },
        'no conftest file' => nil
      }
      environments.each do |environment|
        cases.each do |name, conftest|
          result = policy_run(environment, conftest: conftest)

          expect(result[:exit]).to eq(0), "#{environment}, #{name}: #{result[:output]}"
          expect(result[:output]).to eq(''), "#{environment}, #{name}"
          expect(result[:policy_text].to_s.lines.map(&:chomp)).to eq(['policy: error']), "#{environment}, #{name}"
        end
      end
    end

    it 'writes policy: pass and exits 0 for a clean plan',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'a-clean-plan-is-written-as-policy-pass' do
      environments.each do |environment|
        result = policy_run(environment, conftest: { exit: 0 })

        expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
        expect(result[:output]).to eq('')
        expect(result[:policy_text].to_s.lines.map(&:chomp)).to eq(['policy: pass'])
      end
    end

    it 'appends the policy lines to the report and fails the job on a denial or an error only',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'the-gate-fails-when-the-policy-did-not-pass' do
      cases = { 'pass' => [['policy: pass'], 0], 'denials' => [denial_lines, 1], 'error' => [['policy: error'], 1] }
      environments.each do |environment|
        cases.each do |name, (lines, code)|
          result = gate_policy_run(environment, "#{lines.join("\n")}\n", report: plan_report)
          expected = "#{plan_report}\n#{lines.join("\n")}"

          expect(result[:exit]).to eq(code), "#{environment}, #{name}: #{result[:output]}"
          expect(decoded_report(result).chomp).to eq(expected), "#{environment}, #{name}"
          fenced = fenced_blocks(result[:summary]).map { |_fence, body| body.chomp }
          expect(fenced).to include(expected), "#{environment}, #{name}"
          expect(result[:output]).to eq(code.zero? ? '' : policy_failure(environment)), "#{environment}, #{name}"
        end
      end
    end

    it 'counts a missing, empty or malformed policy result as policy: error and fails the job',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'a-missing-or-unreadable-policy-result-fails-the-gate' do
      cases = {
        'no file' => nil, 'an empty file' => '',
        'pass and a second line' => "policy: pass\nsecond line\n",
        'an upper-case word' => "policy: PASS\n",
        'an escape character' => "policy: dynamodb-deletion-protection: module.\e[31mx\n",
        'error and a denial' => "policy: error\npolicy: #{kms_denial}\n"
      }
      environments.each do |environment|
        cases.each do |name, text|
          result = gate_policy_run(environment, text, report: plan_report)
          report = decoded_report(result).lines.map(&:chomp)
          from_file = text.to_s.lines.map(&:chomp).reject { |line| line == 'policy: error' }

          expect(result[:exit]).to eq(1), "#{environment}, #{name}: #{result[:output]}"
          expect(report.last).to eq('policy: error'), "#{environment}, #{name}"
          expect(report.count('policy: error')).to eq(1), "#{environment}, #{name}"
          expect(report & from_file).to eq([]), "#{environment}, #{name}"
          expect(result[:output]).to eq(policy_failure(environment)), "#{environment}, #{name}"
        end
      end
    end

    it 'still runs bin/tf-plan-check with the same arguments and lets its failure decide',
       requirement: 'each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate',
       scenario: 'the-plan-gate-still-runs-and-still-decides' do
      results = { 'pass' => "policy: pass\n", 'a denial' => "#{denial_lines.first}\n", 'an error' => "policy: error\n" }
      environments.each do |environment|
        %w[true false].each do |approved|
          results.each do |name, text|
            result = gate_policy_run(environment, text, report: plan_report, approved: approved)
            call = result[:tools_log].lines.find { |line| line.start_with?('tf-plan-check ') }

            expect(call).not_to be_nil, "#{environment}, #{approved}, #{name}: the gate did not run"
            arguments = call.split.drop(1)
            expect(arguments).to include('--pull-request'), "#{environment}, #{approved}, #{name}"
            expect(arguments.include?('--allow-stateful-destroy')).to eq(approved == 'true')
            expect(arguments.last).to eq("#{result[:workspace]}/tmp/plan-#{environment}.json")
          end
        end

        ["policy: pass\n", "#{denial_lines.first}\n"].each do |text|
          result = gate_policy_run(environment, text, report: plan_report, exit_code: '1', blocked: blocked_line)

          expect(result[:exit]).to eq(1), "#{environment}: #{result[:output]}"
          expect(result[:output]).to eq("::error::the plan gate of #{environment} failed; the job summary says why\n")
        end
      end
    end
  end
end
