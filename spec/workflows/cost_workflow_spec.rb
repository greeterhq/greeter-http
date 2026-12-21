# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/cost_workflow'

# Red tests for the cost-on-pull-request change (capability:
# cost-on-pull-request), requirement r1 of tasks.md group 1.
#
# Static reads of .github/workflows/cost.yml: triggers, permissions, the single
# job, its steps, and that nothing in it gives the Infracost container AWS
# access (design.md S2). Nothing here reaches AWS, GitHub or Docker.
RSpec.describe 'Cost workflow' do
  include CostWorkflow

  it 'runs on pull_request only, with one Infracost job of least privilege and four steps in order',
     :aggregate_failures,
     requirement: 'the-cost-workflow-runs-on-pull-requests-with-least-privilege-and-no-aws-access',
     scenario: 'trigger-permissions-and-job' do
    data = cost_workflow
    triggers = triggers_of(data)
    job = cost_job
    steps = cost_steps

    expect(triggers).to be_a(Hash)
    expect(triggers.keys).to eq(['pull_request'])
    expect(triggers['pull_request']).to eq('types' => %w[opened synchronize reopened])
    expect(data['permissions']).to eq({})
    expect(job['name']).to eq('Infracost')
    expect(job['permissions']).to eq('contents' => 'read', 'pull-requests' => 'write')
    expect(job['runs-on']).to eq('ubuntu-24.04')
    expect(job['timeout-minutes']).to eq(10)
    expect(steps.size).to eq(4)
    expect(steps[0]['uses']).to start_with('actions/checkout@')
    expect(steps[0].dig('with', 'ref')).to include('pull_request.base.sha')
    expect(steps[1]['uses']).to start_with('actions/checkout@')
    expect(steps[1].dig('with', 'ref')).to include('pull_request.head.sha')
    expect(steps[2]['name']).to eq(CostWorkflow::CHECK_NAME)
    expect(steps[3]['uses']).to start_with('infracost/actions/diff@')
  end

  it 'gives the job no id-token, no AWS action, no environment and no AWS_, TF_VAR_ or GIT_ env',
     :aggregate_failures,
     requirement: 'the-cost-workflow-runs-on-pull-requests-with-least-privilege-and-no-aws-access',
     scenario: 'the-job-has-no-aws-access' do
    data = cost_workflow
    permission_maps = [data['permissions'], cost_job['permissions']].compact
    flagged = env_names(data).select do |name|
      CostWorkflow::ENV_PREFIXES.any? { |prefix| name.upcase.start_with?(prefix) }
    end

    expect(permission_maps.flat_map(&:keys)).not_to include('id-token')
    expect(cost_steps.filter_map { |step| step['uses'] }.grep(%r{\Aaws-actions/})).to be_empty
    expect(cost_job).not_to have_key('environment')
    expect(flagged).to eq([])
    expect(cost_text).not_to match(/vars\.AWS|AWS_PLAN_ROLE_ARN/)
  end

  it 'checks out base and head without credentials and scans the root of each',
     :aggregate_failures,
     requirement: 'the-cost-workflow-runs-on-pull-requests-with-least-privilege-and-no-aws-access',
     scenario: 'base-and-head-are-checked-out-without-credentials-and-the-root-is-scanned' do
    base, head = checkout_steps
    diff = diff_step

    expect(checkout_steps.size).to eq(2)
    expect(base['with']).to include('ref' => '${{ github.event.pull_request.base.sha }}', 'path' => 'base',
                                    'persist-credentials' => false)
    expect(head['with']).to include('ref' => '${{ github.event.pull_request.head.sha }}', 'path' => 'head',
                                    'persist-credentials' => false)
    expect(diff['with']).to include('base-path' => 'base', 'head-path' => 'head')
    expect(diff['with']).not_to have_key('project')
  end
end
