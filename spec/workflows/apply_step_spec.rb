# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/apply_workflow_reader'
require_relative '../support/apply_step_runner'
require_relative '../support/apply_github_data'
require_relative '../support/apply_output_checks'

# Red tests for the apply-on-merge change (capability: apply-on-merge,
# tasks.md 1.5).
#
# Runs the gates, the empty-plan check, the apply and the summary line of each
# apply job sealed as one sequence (design.md D6, D7, S5), once for stage and
# once for prod inside each example. Steps are found by what they run, and a
# step with an `if:` is run only when the condition holds, as on GitHub. A
# step that is missing fails the example with a message.
RSpec.describe 'Apply step' do
  include ApplyWorkflowReader
  include ApplyStepRunner
  include ApplyGithubData
  include ApplyOutputChecks

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:chdir) { "-chdir=#{ApplyWorkflowReader::MERGE_ROOT}" }

  # The gates through the apply and the summary line, in the order of a job.
  def full_chain(environment, digest:, fakes: {})
    keys = %i[gate policy policy_result digest empty apply summary]
    steps = keys.map { |key| apply_step(environment, key) }.uniq
    comments = [bot_comment(good_comment(environment, digests: digest))]
    run_apply_steps(environment, steps, values: { digest: digest },
                                        fakes: { 'FAKE_DIGEST' => digest }.merge(fakes),
                                        setup: ->(dirs) { gh_answer(dirs, 'issues/42/comments', comments) })
  end

  def summary_lines(result) = result[:summary].lines.map(&:strip).reject(&:empty?)

  def apply_calls(result) = terraform_calls(result).grep(/\sapply(\s|\z)/)

  it 'applies the saved plan of the merge root once the gates pass, with its output in a file, and summarises it',
     requirement: 'the-saved-plan-is-applied-last-and-an-empty-plan-applies-nothing',
     scenario: 'a-passing-plan-is-applied-and-summarised' do
    environments.each do |environment|
      digest = digest_for(environment)
      result = full_chain(environment, digest: digest)
      call = apply_calls(result).first
      line = summary_lines(result).select { |text| [environment, '#42', digest].all? { |part| text.include?(part) } }

      expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
      expect(apply_calls(result).size).to eq(1), "#{environment}: terraform apply ran #{apply_calls(result).size} times"
      expect(call).to include(chdir, '-input=false', '-lock-timeout=10m')
      expect(call).to match(%r{\S*tmp/#{environment}\.tfplan\z})
      expect(leaked(result[:output] + result[:summary], plan_marker)).to eq([]),
"#{environment}: apply output reached the log"
      expect(result[:files]).to include(plan_marker), "#{environment}: the apply output is in no file under tmp/"
      expect(line.size).to eq(1),
"#{environment}: summary lines naming the environment, #42 and the digest: #{line.inspect}"
    end
  end

  it 'writes a notice and applies nothing when the plan is empty, and leaves the prod job to run',
     requirement: 'the-saved-plan-is-applied-last-and-an-empty-plan-applies-nothing',
     scenario: 'an-empty-plan-writes-a-notice-and-applies-nothing' do
    expect(apply_job('prod')['if']).to be_nil, 'the prod job has an if: that could skip it after an empty stage plan'
    environments.each do |environment|
      empty = ApplyWorkflowReader::EMPTY_DIGEST
      result = full_chain(environment, digest: empty,
                                       fakes: { 'FAKE_COUNTS' => 'import 0, add 0, change 0, destroy 0' })
      notice = summary_lines(result).grep(/empty/i)

      expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
      expect(step_result(result, apply_step(environment, :empty))[:ran]).to be(true)
      expect(apply_calls(result)).to eq([]), "#{environment}: terraform apply ran on an empty plan"
      expect(notice.grep(/nothing/i)).not_to be_empty,
"#{environment}: no empty-plan notice in #{summary_lines(result).inspect}"
      expect(summary_lines(result).grep(/\AApplied/)).to eq([]), "#{environment}: an Applied line on an empty plan"
    end
  end

  it 'logs only the masked Error lines of a failed apply and writes no Applied line',
     requirement: 'the-saved-plan-is-applied-last-and-an-empty-plan-applies-nothing',
     scenario: 'a-failed-apply-logs-only-error-lines' do
    environments.each do |environment|
      applying = apply_step(environment, :apply)
      result = full_chain(environment, digest: digest_for(environment), fakes: { 'FAKE_FAIL' => 'apply' })

      expect(result[:exit]).to eq(1), "#{environment}: exit #{result[:exit]}\n#{result[:output]}"
      expect(result[:failed]).to eq(applying)
      expect_only_masked_error_lines(result, applying)
      expect(summary_lines(result).grep(/\AApplied/)).to eq([]), "#{environment}: an Applied line after a failed apply"
    end
  end
end
