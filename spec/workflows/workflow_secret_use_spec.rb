# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/cost_workflow'
require_relative '../support/cost_checks'

# Red tests for the cost-on-pull-request change (capability:
# cost-on-pull-request), requirement r3 of tasks.md group 1.
#
# No workflow under .github/workflows uses pull_request_target, secrets:
# inherit, toJSON(secrets) or the secrets[ bracket form (design.md D12). The
# scan must include cost.yml, so the ban is checked on the file this change
# adds; cost.yml is also the clean control of the fixture example.
RSpec.describe 'Workflow secret use' do
  include CostWorkflow
  include CostChecks

  let(:clean_fixture) do
    <<~YAML
      name: Clean
      on:
        pull_request:
          types: [opened]
      permissions: {}
      jobs:
        build:
          runs-on: ubuntu-24.04
          steps:
            - name: Use one secret
              env:
                KEY: ${{ secrets.SOME_KEY }}
              run: 'true'
    YAML
  end

  it 'finds no forbidden form in any workflow, cost.yml included',
     :aggregate_failures,
     requirement: 'no-workflow-uses-pull-request-target-secrets-inherit-or-tojson-secrets',
     scenario: 'no-workflow-uses-a-forbidden-form' do
    files = Dir.glob(File.join(repo_root, '.github', 'workflows', '*.yml'))
    found = files.to_h { |file| [File.basename(file), forbidden_forms(File.read(file))] }

    expect(found.keys).to include('cost.yml')
    expect(found.reject { |_name, forms| forms.empty? }).to eq({})
  end

  it 'reports each forbidden form in a fixture, and nothing for a clean one',
     :aggregate_failures,
     requirement: 'no-workflow-uses-pull-request-target-secrets-inherit-or-tojson-secrets',
     scenario: 'the-check-catches-each-form' do
    target = "name: A\non: [pull_request_target]\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps: []\n"
    inherit = "name: B\non: pull_request\njobs:\n  b:\n    uses: ./.github/workflows/x.yml\n    secrets: inherit\n"
    head = "name: %s\non: pull_request\njobs:\n  j:\n    runs-on: x\n    steps:\n      - env:\n          K: "
    to_json = "#{format(head, 'C')}${{ toJson( secrets ) }}\n"
    bracket = "#{format(head, 'D')}${{ SECRETS [ 'Any_Key' ] }}\n"

    expect(forbidden_forms(target)).to eq(['pull_request_target'])
    expect(forbidden_forms(inherit)).to eq(['secrets: inherit'])
    expect(forbidden_forms(to_json)).to eq(['toJSON(secrets)'])
    expect(forbidden_forms(bracket)).to eq(['secrets['])
    expect(forbidden_forms(clean_fixture)).to eq([])
    expect(forbidden_forms(cost_text)).to eq([])
  end
end
