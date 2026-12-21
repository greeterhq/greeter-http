# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/cost_workflow'
require_relative '../support/cost_checks'

# Red tests for the cost-on-pull-request change (capability:
# cost-on-pull-request), requirement r2 of tasks.md group 1.
#
# The step "Check the Infracost token" and the diff step (design.md D2, S4, S5,
# S7). The check step's run body runs sealed; nothing here reaches AWS, GitHub
# or Docker.
RSpec.describe 'Cost workflow token handling' do
  include CostWorkflow
  include CostChecks

  it 'gives the check step only the comparison in its env',
     :aggregate_failures,
     requirement: 'the-infracost-token-is-checked-in-one-step-and-passed-in-one-other',
     scenario: 'the-check-step-has-only-the-comparison-in-its-env' do
    step = check_step

    expect(step['id'].to_s).not_to be_empty
    expect(step).not_to have_key('uses')
    expect(step).not_to have_key('with')
    expect(step['env']).to eq('HAS_TOKEN' => CostWorkflow::TOKEN_EXPRESSION)
    expect(step['run'].to_s).not_to be_empty
    expect(step['run']).not_to include('${{')
  end

  it 'writes present=false and one fixed notice for an empty token, and exits 0',
     :aggregate_failures,
     requirement: 'the-infracost-token-is-checked-in-one-step-and-passed-in-one-other',
     scenario: 'an-empty-token-writes-a-fixed-notice-and-the-job-passes' do
    result = run_check('false')

    expect(result[:exit]).to eq(0)
    expect(result[:output]).to eq("present=false\n")
    expect(result[:stdout]).to eq("#{CostWorkflow::NOTICE}\n")
    expect(result[:stderr]).to eq('')
  end

  it 'counts only the exact word true as a token',
     :aggregate_failures,
     requirement: 'the-infracost-token-is-checked-in-one-step-and-passed-in-one-other',
     scenario: 'only-the-word-true-counts-as-a-token' do
    present = run_check('true')

    expect(present).to include(exit: 0, output: "present=true\n", stdout: '', stderr: '')
    ['', nil, 'True', '1', 'yes'].each do |value|
      absent = run_check(value)
      expect(absent).to include(exit: 0, output: "present=false\n", stdout: "#{CostWorkflow::NOTICE}\n")
    end
  end

  it 'runs the diff step only when present is true, with only the four expected inputs',
     :aggregate_failures,
     requirement: 'the-infracost-token-is-checked-in-one-step-and-passed-in-one-other',
     scenario: 'the-diff-step-runs-only-when-the-token-is-present' do
    diff = diff_step
    check = check_step

    expect(cost_steps.index(diff)).to be > cost_steps.index(check)
    expect(diff['if']).to eq("steps.#{check['id']}.outputs.present == 'true'")
    expect(diff.dig('with', 'api-key')).to eq(CostWorkflow::API_KEY_EXPRESSION)
    expect(diff).not_to have_key('env')
    expect(diff_with_problems(diff)).to eq([])
    %w[github-token repo-url pr-number github-owner github-repo].each do |extra|
      widened = diff.merge('with' => diff['with'].merge(extra => 'x'))
      expect(diff_with_problems(widened)).not_to eq([]), "an extra #{extra} input must fail"
    end
  end

  it 'names the token in two places only, in any letter case and in the bracket form',
     :aggregate_failures,
     requirement: 'the-infracost-token-is-checked-in-one-step-and-passed-in-one-other',
     scenario: 'the-token-is-named-in-two-places-only' do
    found = Dir.glob(File.join(repo_root, '.github', 'workflows', '*.yml')).flat_map do |file|
      data = YAML.safe_load_file(file, aliases: false)
      token_mentions(data).map { |path| [File.basename(file), mention_location(data, path)] }
    end
    expected = [['cost.yml', "step:#{check_step['name']}/env/HAS_TOKEN"],
                ['cost.yml', "step:#{diff_step['name']}/with/api-key"]]

    expect(found).to match_array(expected)

    fixture = YAML.safe_load(<<~YAML, aliases: false)
      jobs:
        build:
          steps:
            - name: Lower
              env:
                A: ${{ secrets.infracost_cli_authentication_token }}
            - name: Bracket
              env:
                B: ${{ secrets['INFRACOST_CLI_AUTHENTICATION_TOKEN'] }}
    YAML
    expect(token_mentions(fixture).size).to eq(2)
  end
end
