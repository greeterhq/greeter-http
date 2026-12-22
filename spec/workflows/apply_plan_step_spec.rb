# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/apply_workflow_reader'
require_relative '../support/apply_step_runner'
require_relative '../support/apply_output_checks'

# Red tests for the apply-on-merge change (capability: apply-on-merge,
# tasks.md 1.3).
#
# Runs the init, state read, package, plan and show steps of each apply job
# sealed (design.md D5, S5), once for stage and once for prod inside each
# example, with the stub terraform and the stub bin/package-lambda of
# spec/fixtures/apply. Steps are found by what they run. A step that is
# missing fails the example with a message.
RSpec.describe 'Apply plan steps' do
  include ApplyWorkflowReader
  include ApplyStepRunner
  include ApplyOutputChecks

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:chdir) { "-chdir=#{ApplyWorkflowReader::MERGE_ROOT}" }

  def steps_for(environment, *keys) = keys.map { |key| apply_step(environment, key) }.uniq

  def plan_chain(environment, **)
    run_apply_steps(environment, steps_for(environment, :init, :output, :plan, :show), **)
  end

  it 'plans the merge root with the decided arguments and runs every terraform command in it',
     requirement: 'the-merge-plan-is-made-as-plan-yml-makes-it-and-goes-only-to-files',
     scenario: 'the-plan-call-has-the-decided-arguments' do
    environments.each do |environment|
      result = plan_chain(environment, values: { tag: 'v0.5.34' })
      calls = terraform_calls(result)
      plan = calls.find { |line| line.match?(/\splan(\s|\z)/) }

      expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
      %w[init output plan show].each do |command|
        expect(calls.any? do |line|
          line.match?(/\s#{command}(\s|\z)/)
        end).to be(true), "#{environment}: no #{command} call"
      end
      expect(calls).to all(include(chdir))
      expect(plan).to include('-lock-timeout=10m', '-input=false')
      expect(plan).to match(/-var-file[= ]#{environment}\.tfvars/)
      expect(plan).to match(/-var[= ]release_tag=v0\.5\.34(\s|\z)/)
      expect(plan).to match(/-var[= ]root_ref=#{v(:merge_sha)}(\s|\z)/)
      expect(plan).to match(%r{-out[= ]\S*tmp/#{environment}\.tfplan(\s|\z)})
      expect(plan).not_to include('-lock=false')
    end
  end

  it 'logs only the Error lines of a failed plan, between stop-commands markers, and keeps the rest in files',
     requirement: 'the-merge-plan-is-made-as-plan-yml-makes-it-and-goes-only-to-files',
     scenario: 'a-failed-plan-logs-only-error-lines' do
    environments.each do |environment|
      steps = steps_for(environment, :init, :output, :plan, :show)
      failing = steps_for(environment, :plan).first
      tokens = Array.new(2) do
        result = run_apply_steps(environment, steps, fakes: { 'FAKE_FAIL' => 'plan' })
        expect(result[:exit]).to eq(1), "#{environment}: exit #{result[:exit]}\n#{result[:output]}"
        expect(result[:failed]).to eq(failing)
        expect(result[:files]).to include(plan_marker), "#{environment}: the plan output is in no file under tmp/"
        expect_only_masked_error_lines(result, failing)
      end

      expect(tokens.uniq.size).to eq(2), "#{environment}: the stop-commands token is not made at run time"
      expect(failing['run']).not_to include(tokens.first)
    end
  end

  it 'masks ARNs and account numbers, and logs only Error lines, when a step before the apply fails',
     requirement: 'the-merge-plan-is-made-as-plan-yml-makes-it-and-goes-only-to-files',
     scenario: 'masked-values-and-files-for-init-state-read-and-package' do
    all = %i[init output package plan show]
    environments.each do |environment|
      success = run_apply_steps(environment, steps_for(environment, *all))
      expect(success[:exit]).to eq(0), "#{environment}: #{success[:output]}"
      expect(leaked(success[:output] + success[:summary], plan_marker)).to eq([]),
"#{environment}: output reached the log"
      expect(success[:files]).to include(plan_marker)

      chain = %i[init output plan show]
      { 'init' => %i[init], 'output' => %i[init output], 'plan' => chain, 'show' => chain }.each do |command, keys|
        result = run_apply_steps(environment, steps_for(environment, *keys), fakes: { 'FAKE_FAIL' => command })
        expect(result[:exit]).to eq(1), "#{environment}, #{command}: exit #{result[:exit]}"
        expect(leaked(result[:output] + result[:summary], plan_marker, account, 'arn:aws')).to eq([]),
"#{environment}, #{command}"
        expect(error_line?(result[:output])).to be(true), "#{environment}, #{command}: no ::error:: line"
        next if command == 'output'

        expect(stop_block(result[:output])[:between]).to include(match(/\A(│ )?Error:/))
      end
      masked = run_apply_steps(environment, steps_for(environment, :init, :output, :plan, :show),
                               fakes: { 'FAKE_FAIL' => 'plan' })
      expect(stop_block(masked[:output])[:between].join("\n")).to include('REDACTED')

      packaged = run_apply_steps(environment, steps_for(environment, :package), fakes: { 'FAKE_PACKAGE_FAIL' => '1' })
      expect(packaged[:exit]).to eq(1)
      expect(leaked(packaged[:output] + packaged[:summary], plan_marker, account, 'arn:aws')).to eq([])
      expect(error_line?(packaged[:output])).to be(true), "#{environment}, package: no ::error:: line"
    end
    text = File.exist?(apply_path) ? File.read(apply_path) : ''
    expect(text).not_to match(/TF_LOG|\bset\s+-\w*x|\bbash\s+-\w*x/)
  end
end
