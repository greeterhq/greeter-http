# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the plan-on-pull-request change (capability: shared-iam-roles).
#
# bin/tf-plan-check --shared picks the shape of a plan (design.md D6): any
# import means the adoption plan, else a create of module.plan_role resources
# means the plan role plan, else the drift role plan. The plan role plan
# passes only when its two creates are the only changes.
#
# spec/fixtures/tf_plan/plan-role.json is that plan: the eight resources of
# the shared root as no-ops and the two creates of module.plan_role. Each
# failure case changes a copy of it.
RSpec.describe 'bin/tf-plan-check --shared with the plan role' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-plan-check') }
  let(:role) { 'module.plan_role.aws_iam_role.this' }
  let(:policy) { 'module.plan_role.aws_iam_role_policy.this' }
  let(:prod_role) { 'module.cd_prod_role.aws_iam_role.this' }
  let(:slo_policy) { 'module.slo_report_role.aws_iam_role_policy.this' }
  let(:drift_role) { 'module.drift_role.aws_iam_role.this' }

  def plan_role_plan = JSON.parse(File.read(File.join(repo_root, 'spec', 'fixtures', 'tf_plan', 'plan-role.json')))

  def run_gate(plan)
    expect(File.executable?(script)).to be(true), 'bin/tf-plan-check is missing or not executable'
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'plan.json')
      File.write(path, JSON.generate(plan))
      stdout, stderr, status = Open3.capture3(script, '--shared', path)
      { exit: status.exitstatus, stdout: stdout, stderr: stderr }
    end
  end

  def entry(plan, address)
    plan['resource_changes'].find { |change| change['address'] == address } || raise("no #{address} in the fixture")
  end

  def without(plan, address)
    plan['resource_changes'].reject! { |change| change['address'] == address }
    plan
  end

  def with_actions(plan, address, actions, after: nil)
    change = entry(plan, address)['change']
    change['actions'] = actions
    change['after'] = after
    change['before'] = nil if actions == ['create']
    plan
  end

  def with_update(plan)
    change = entry(plan, slo_policy)['change']
    change['actions'] = ['update']
    change['after'] = change['after'].merge('policy' => 'fixture-policy-wider')
    plan
  end

  def with_replace(plan)
    change = entry(plan, prod_role)['change']
    change['actions'] = %w[delete create]
    change['after'] = change['after'].merge('name' => 'greeter-http-cd-prod')
    change['replace_paths'] = [['name']]
    plan
  end

  def with_drift_creates(plan)
    %w[aws_iam_role.this aws_iam_role_policy.this].each do |name|
      address = "module.drift_role.#{name}"
      with_actions(plan, address, ['create'], after: entry(plan, address)['change']['after'])
    end
    plan
  end

  def with_extra_create(plan)
    plan['resource_changes'] << {
      'address' => 'aws_iam_role.extra', 'mode' => 'managed', 'type' => 'aws_iam_role', 'name' => 'extra',
      'change' => { 'actions' => ['create'], 'before' => nil, 'after' => { 'name' => 'extra' },
                    'after_unknown' => {}, 'before_sensitive' => false, 'after_sensitive' => {} }
    }
    plan
  end

  def with_import(plan)
    entry(plan, prod_role)['change']['importing'] = { 'id' => 'greeter-http-cd-deploy' }
    plan
  end

  # Label => [address named on stderr, word on its line, mutation of the plan].
  def extra_cases
    {
      'the drift role creates' => [drift_role, 'create', ->(plan) { with_drift_creates(plan) }],
      'another create' => ['aws_iam_role.extra', 'create', ->(plan) { with_extra_create(plan) }],
      'an update' => [slo_policy, 'policy', ->(plan) { with_update(plan) }],
      'a delete' => [slo_policy, 'delete', ->(plan) { with_actions(plan, slo_policy, ['delete']) }],
      'a replace' => [prod_role, 'replace', ->(plan) { with_replace(plan) }],
      'an import' => [role, 'create', ->(plan) { with_import(plan) }]
    }
  end

  it 'passes the plan that only creates the plan role and its policy',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'the-plan-role-plan-passes-the-shared-gate' do
    result = run_gate(plan_role_plan)

    expect(result[:stdout]).to include('plan-check: import 0, add 2, change 0, destroy 0')
    expect(result[:exit]).to eq(0), result[:stderr]
    expect(result[:stderr]).to eq('')
  end

  it 'fails a plan role plan that misses a create or holds anything more, naming each resource',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'a-malformed-plan-role-plan-fails-the-shared-gate' do
    { 'only the role created' => policy, 'only the policy created' => role }.each do |name, absent|
      result = run_gate(without(plan_role_plan, absent))

      expect(result[:exit]).to eq(1), "#{name}: expected exit 1, got #{result[:exit]}"
      expect(result[:stderr].lines.map(&:chomp)).to include("#{absent}: create missing"), "#{name}: #{result[:stderr]}"
    end

    extra_cases.each do |name, (address, word, mutate)|
      result = run_gate(mutate.call(plan_role_plan))

      expect(result[:exit]).to eq(1), "#{name}: expected exit 1, got #{result[:exit]} (#{result[:stderr]})"
      line = result[:stderr].lines.find { |text| text.include?(address) }
      expect(line).not_to be_nil, "#{name}: no stderr line names #{address}"
      expect(line).to include(word), "#{name}: the line for #{address} does not name #{word}"
    end
  end
end
