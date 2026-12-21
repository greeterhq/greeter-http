# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/plan_workflow'
require_relative '../support/plan_step_runner'

# Red tests for the policy-on-pull-request change (capability:
# plan-on-pull-request), requirement "A change to policy alone does not plan".
#
# Reads and runs the relevance check of each plan job sealed, with a stubbed
# gh (spec/support/plan_step_runner.rb). Nothing reaches AWS or GitHub.
RSpec.describe 'Plan relevance and policy' do
  include PlanWorkflow
  include PlanWorkflow::Steps
  include PlanStepRunner

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:environments) { %w[stage prod] }
  let(:relevant_paths) do
    %w[infra/terraform/greeter-http/ bin/tf-plan-check bin/package-lambda .github/workflows/plan.yml docs/slos.yaml]
  end

  def relevance_step(environment)
    steps = plan_steps(environment)
    steps[relevance_index(steps)]
  end

  def changed(*entries)
    entries.map { |entry| entry.is_a?(Hash) ? entry : { 'filename' => entry, 'status' => 'modified' } }
  end

  def relevance_run(environment, answer)
    run_step(relevance_step(environment), setup: ->(dir) { gh_answer(dir, 'pulls/42/files', answer) })
  end

  describe 'requirement: a change to policy alone does not plan' do
    it 'lists exactly the five relevant paths and none that starts with policy',
       requirement: 'a-change-to-policy-alone-does-not-plan',
       scenario: 'the-relevant-list-does-not-hold-policy' do
      environments.each do |environment|
        listed = relevance_step(environment).dig('env', 'RELEVANT_PATHS').to_s.split

        expect(listed).to eq(relevant_paths), environment
        expect(listed.grep(/\Apolicy/)).to eq([]), environment
      end
    end

    it 'writes relevant=false and a notice for a pull request that changes only policy, and true with the root',
       requirement: 'a-change-to-policy-alone-does-not-plan',
       scenario: 'a-pull-request-that-changes-only-policy-plans-nothing' do
      renamed = { 'filename' => 'policy/plan/new.rego', 'status' => 'renamed',
                  'previous_filename' => 'policy/plan/old.rego' }
      only_policy = changed('policy/plan/iam.rego', 'policy/plan/iam_test.rego', renamed)
      with_root = changed('policy/plan/iam.rego', 'infra/terraform/greeter-http/main.tf')
      environments.each do |environment|
        none = relevance_run(environment, only_policy)
        expect(none[:exit]).to eq(0), "#{environment}: #{none[:output]}"
        expect(outputs(none[:github_output])['relevant']).to eq('false'), environment
        expect(none[:summary]).to match(/no relevant file changed/i), environment
        expect(none[:summary]).to match(/no plan runs/i), environment

        planned = relevance_run(environment, with_root)
        expect(outputs(planned[:github_output])['relevant']).to eq('true'), environment
      end
    end
  end
end
