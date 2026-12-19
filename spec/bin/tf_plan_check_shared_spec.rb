# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the adopt-shared-roles change (capability: shared-iam-roles).
#
# bin/tf-plan-check --shared PLAN_JSON is the gate on the shared root's first
# plan (design.md D5). It passes only when the four live resources are
# imported, the stage CD role and its policy are the only creates, and the only
# updates are the prod CD role's assume_role_policy and its policy's policy.
#
# spec/fixtures/tf_plan/shared-adoption.json is that plan; each failure case
# changes a copy of it.
RSpec.describe 'bin/tf-plan-check --shared' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-plan-check') }
  let(:prod_role) { 'module.cd_prod_role.aws_iam_role.this' }
  let(:prod_policy) { 'module.cd_prod_role.aws_iam_role_policy.this' }
  let(:slo_role) { 'module.slo_report_role.aws_iam_role.this' }
  let(:slo_policy) { 'module.slo_report_role.aws_iam_role_policy.this' }
  let(:drift_role) { 'module.drift_role.aws_iam_role.this' }

  def fresh_plan = JSON.parse(File.read(File.join(repo_root, 'spec', 'fixtures', 'tf_plan', 'shared-adoption.json')))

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

  # Merges before: and after: values into an entry and makes it an update.
  def update(plan, address, before:, after:)
    change = entry(plan, address)['change']
    change['actions'] = ['update']
    change['before'] = change['before'].merge(before)
    change['after'] = change['after'].merge(after)
    plan
  end

  it 'passes the shared adoption plan and prints its summary',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'the-adoption-plan-passes-the-shared-gate' do
    result = run_gate(fresh_plan)

    expect(result[:stdout]).to include('plan-check: import 4, add 2, change 2, destroy 0')
    expect(result[:exit]).to eq(0), result[:stderr]
    expect(result[:stderr]).to eq('')
  end

  it 'fails every other change and names the resource with its action or attributes',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'any-other-change-fails-the-shared-gate' do
    extra_role = 'aws_iam_role.extra'
    cases = {
      'an SLO role change' => [
        slo_role, 'description',
        ->(plan) { update(plan, slo_role, before: { 'description' => nil }, after: { 'description' => 'changed' }) }
      ],
      'an SLO policy change' => [
        slo_policy, 'policy',
        ->(plan) { update(plan, slo_policy, before: {}, after: { 'policy' => 'fixture-policy-wider' }) }
      ],
      'a prod role description change' => [
        prod_role, 'description',
        ->(plan) { update(plan, prod_role, before: {}, after: { 'description' => 'changed' }) }
      ],
      'a create other than the stage role and its policy' => [
        extra_role, 'create',
        lambda do |plan|
          plan['resource_changes'] << {
            'address' => extra_role, 'mode' => 'managed', 'type' => 'aws_iam_role', 'name' => 'extra',
            'change' => { 'actions' => ['create'], 'before' => nil, 'after' => { 'name' => 'extra' },
                          'after_unknown' => {}, 'before_sensitive' => false, 'after_sensitive' => {} }
          }
          plan
        end
      ],
      'a delete' => [
        slo_policy, 'delete',
        lambda do |plan|
          change = entry(plan, slo_policy)['change']
          change.delete('importing')
          change['actions'] = ['delete']
          change['after'] = nil
          plan
        end
      ],
      'a replacement' => [
        prod_role, 'replace',
        lambda do |plan|
          change = entry(plan, prod_role)['change']
          change['actions'] = %w[delete create]
          change['after'] = change['after'].merge('name' => 'greeter-http-cd-prod')
          change['replace_paths'] = [['name']]
          plan
        end
      ],
      'a missing import' => [
        slo_role, 'import',
        lambda do |plan|
          plan['resource_changes'].reject! { |change| change['address'] == slo_role }
          plan
        end
      ]
    }

    cases.each do |label, (address, word, mutate)|
      result = run_gate(mutate.call(fresh_plan))

      expect(result[:exit]).to eq(1), "#{label}: expected exit 1, got #{result[:exit]} (#{result[:stderr]})"
      line = result[:stderr].lines.find { |text| text.include?(address) }
      expect(line).not_to be_nil, "#{label}: no stderr line names #{address}"
      expect(line).to include(word), "#{label}: the line for #{address} does not name #{word}"
    end

    # detect-drift: the drift role plan with anything more is refused too.
    drift_cases.each do |label, (address, word, mutate)|
      result = run_gate(mutate.call(drift_plan))

      expect(result[:exit]).to eq(1), "drift plan with #{label}: expected exit 1, got #{result[:exit]}"
      line = result[:stderr].lines.find { |text| text.include?(address) }
      expect(line).not_to be_nil, "drift plan with #{label}: no stderr line names #{address}"
      expect(line).to include(word), "drift plan with #{label}: the line for #{address} does not name #{word}"
    end
  end

  # spec/fixtures/tf_plan/shared-drift-role.json: the six adopted resources as
  # no-ops and the two creates of module.drift_role (detect-drift design.md D4).
  def drift_plan = JSON.parse(File.read(File.join(repo_root, 'spec', 'fixtures', 'tf_plan', 'shared-drift-role.json')))

  def with_import(plan)
    entry(plan, prod_role)['change']['importing'] = { 'id' => 'greeter-http-cd-deploy' }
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

  def with_delete(plan)
    change = entry(plan, slo_policy)['change']
    change['actions'] = ['delete']
    change['after'] = nil
    plan
  end

  # Label => [address named on stderr, word on its line, mutation of the drift plan].
  def drift_cases
    {
      'an update' => [slo_policy, 'policy',
                      ->(plan) { update(plan, slo_policy, before: {}, after: { 'policy' => 'fixture-policy-wider' }) }],
      'an import' => [drift_role, 'create', ->(plan) { with_import(plan) }],
      'a third create' => ['aws_iam_role.extra', 'create', ->(plan) { with_extra_create(plan) }],
      'a delete' => [slo_policy, 'delete', ->(plan) { with_delete(plan) }]
    }
  end

  it 'passes the plan that only creates the drift role and its policy',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'the-drift-role-plan-passes-the-shared-gate' do
    result = run_gate(drift_plan)

    expect(result[:stdout]).to include('plan-check: import 0, add 2, change 0, destroy 0')
    expect(result[:exit]).to eq(0), result[:stderr]
    expect(result[:stderr]).to eq('')
  end
end
