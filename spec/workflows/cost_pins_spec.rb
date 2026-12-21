# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'
require_relative '../support/cost_workflow'
require_relative '../support/cost_checks'

# Red tests for the cost-on-pull-request change (capability:
# cost-on-pull-request), requirement r5 of tasks.md group 1.
#
# bin/check-action-pins reads only `uses:` lines, so it cannot see the image
# digest of the diff step. These examples pin the exact action SHA, the exact
# `# v5.0.2` comment and the exact digest (design.md D3, S3), and show that the
# same check rejects a moved pin. Nothing here reaches the network.
RSpec.describe 'Cost workflow pins' do
  include CostWorkflow
  include CostChecks

  def diff_workflow(uses:, version: CostChecks::DIGEST)
    inputs = ['api-key: ${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN }}', 'base-path: base', 'head-path: head']
    inputs << "version: #{version}" if version
    <<~YAML
      name: Cost
      on: pull_request
      jobs:
        infracost:
          runs-on: ubuntu-24.04
          steps:
            - name: Infracost diff
              uses: #{uses} # v5.0.2
              with:
      #{inputs.map { |line| "          #{line}" }.join("\n")}
    YAML
  end

  it 'passes bin/check-action-pins and uses only the two expected actions with the plan.yml checkout SHA',
     :aggregate_failures,
     requirement: 'every-action-in-cost-yml-is-pinned-and-the-infracost-pins-are-exact',
     scenario: 'check-action-pins-passes-on-cost-yml' do
    cost_text
    output, status = Open3.capture2e(RbConfig.ruby, File.join(repo_root, 'bin', 'check-action-pins'),
                                     '.github/workflows/cost.yml', chdir: repo_root)
    plan_checkout = File.read(File.join(repo_root, '.github', 'workflows', 'plan.yml'))[%r{actions/checkout@\h{40}}]
    actions = cost_steps.filter_map { |step| step['uses'] }.map { |uses| uses.split('@').first }

    expect(output).to eq('')
    expect(status.success?).to be(true)
    expect(actions.uniq.sort).to eq(%w[actions/checkout infracost/actions/diff])
    expect(checkout_steps.map { |step| step['uses'] }.uniq).to eq([plan_checkout])
  end

  it 'uses the exact action SHA, the exact v5.0.2 comment and the exact image digest',
     :aggregate_failures,
     requirement: 'every-action-in-cost-yml-is-pinned-and-the-infracost-pins-are-exact',
     scenario: 'the-action-sha-and-the-image-digest-are-exact' do
    diff = diff_step

    expect(diff['uses']).to eq('infracost/actions/diff@57439dfedd082925ec2ea437469312b772518f17')
    expect(diff.dig('with', 'version')).to eq('sha256:ee7fa104b8e611ee7950bff2b933b41f9a142f75e1cb72d5f521cc96be3de967')
    expect(cost_text).to match(%r{^\s*(?:-\s+)?uses: infracost/actions/diff@\h{40} # v5\.0\.2$})
    expect(pin_problems(cost_text)).to eq([])
  end

  it 'rejects a tag, another SHA, another digest and a missing version, and accepts the exact pins',
     :aggregate_failures,
     requirement: 'every-action-in-cost-yml-is-pinned-and-the-infracost-pins-are-exact',
     scenario: 'a-moved-pin-fails-the-check' do
    exact = CostChecks::DIFF_USES
    sha = CostChecks::ACTION_SHA
    digest = CostChecks::DIGEST

    expect(pin_problems(diff_workflow(uses: exact))).to eq([])
    expect(pin_problems(cost_text)).to eq([])
    expect(pin_problems(diff_workflow(uses: 'infracost/actions/diff@v5.0.2')).join).to include(sha)
    expect(pin_problems(diff_workflow(uses: "infracost/actions/diff@#{'a' * 40}")).join).to include(sha)
    expect(pin_problems(diff_workflow(uses: exact, version: "sha256:#{'0' * 64}")).join).to include(digest)
    expect(pin_problems(diff_workflow(uses: exact, version: nil)).join).to include(digest)
  end
end
