# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the deploy-with-terraform change (capability: terraform-deploy).
#
# bin/tf-plan-check --release PLAN_JSON is the gate CD runs on every plan
# before it applies (design.md D4). It passes only what a CD role can apply: an
# update of the function that leaves its role alone, and the table's
# deletion_protection_enabled going from false to true. Everything else fails.
#
# spec/fixtures/tf_plan/release-code-update.json is a code release: one update
# of the function (source_code_hash and filename) and no-ops for the table, an
# alarm and the paging topic. Each example changes a copy of it.
RSpec.describe 'bin/tf-plan-check --release' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-plan-check') }
  let(:function) { 'module.api.aws_lambda_function.this' }
  let(:table) { 'module.counter.aws_dynamodb_table.this' }
  let(:alarm) { 'module.observability.aws_cloudwatch_metric_alarm.http_5xx' }
  let(:topic) { 'module.observability.aws_sns_topic.paging' }
  let(:hint) { 'apply from main first (runbook)' }

  let(:fixture) { File.join(repo_root, 'spec', 'fixtures', 'tf_plan', 'release-code-update.json') }

  def fresh_plan = JSON.parse(File.read(fixture))

  def run_gate(plan)
    expect(File.executable?(script)).to be(true), 'bin/tf-plan-check is missing or not executable'
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'plan.json')
      File.write(path, JSON.generate(plan))
      stdout, stderr, status = Open3.capture3(script, '--release', path)
      { exit: status.exitstatus, stdout: stdout, stderr: stderr }
    end
  end

  def entry(plan, address)
    plan['resource_changes'].find { |change| change['address'] == address } || raise("no #{address} in the fixture")
  end

  # Makes an entry an update, merging before: and after: into its values.
  def update(plan, address, before: {}, after: {}, unknown: {})
    change = entry(plan, address)['change']
    change['actions'] = ['update']
    change['before'] = change['before'].merge(before)
    change['after'] = change['after'].merge(after)
    change['after_unknown'] = change['after_unknown'].merge(unknown)
    plan
  end

  def no_op(plan, address)
    change = entry(plan, address)['change']
    change['actions'] = ['no-op']
    change['after'] = change['before']
    change['after_unknown'] = {}
    plan
  end

  def line_for(text, address)
    text.lines.find { |line| line.include?(address) }
  end

  it 'passes a code release and lists the function with its changed attributes',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'a-code-release-passes-and-is-listed' do
    result = run_gate(fresh_plan)

    expect(result[:exit]).to eq(0), result[:stderr]
    expect(result[:stdout]).to include('plan-check: import 0, add 0, change 1, destroy 0')
    line = line_for(result[:stdout], function)
    expect(line).not_to be_nil, "stdout does not list #{function}"
    expect(line).to include('update', 'filename', 'source_code_hash')
  end

  it 'passes turning deletion protection on and lists the table',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'turning-deletion-protection-on-passes' do
    plan = no_op(fresh_plan, function)
    update(plan, table, before: { 'deletion_protection_enabled' => false },
                        after: { 'deletion_protection_enabled' => true })
    result = run_gate(plan)

    expect(result[:exit]).to eq(0), result[:stderr]
    expect(line_for(result[:stdout], table)).to include('update deletion_protection_enabled')
  end

  it 'fails a change the CD role cannot apply, naming each resource with the hint',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'a-change-the-cd-role-can-t-apply-fails' do
    subscription = 'module.observability.aws_sns_topic_subscription.email[0]'
    plan = update(fresh_plan, alarm, before: { 'threshold' => 1 }, after: { 'threshold' => 2 })
    plan['resource_changes'] << {
      'address' => subscription, 'mode' => 'managed', 'type' => 'aws_sns_topic_subscription', 'name' => 'email',
      'change' => { 'actions' => ['create'], 'before' => nil, 'after' => { 'protocol' => 'email' },
                    'after_unknown' => { 'arn' => true }, 'before_sensitive' => false, 'after_sensitive' => {} }
    }
    result = run_gate(plan)

    expect(result[:exit]).to eq(1)
    alarm_line = line_for(result[:stderr], alarm)
    subscription_line = line_for(result[:stderr], subscription)
    expect(alarm_line).to include('update', 'threshold', hint)
    expect(subscription_line).to include('create', hint)
  end

  it 'fails a delete, a replace and an import, naming each',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'a-delete-replace-or-import-fails' do
    cases = {
      'a delete' => [topic, 'delete', lambda do |plan|
        change = entry(plan, topic)['change']
        change['actions'] = ['delete']
        change['after'] = nil
        plan
      end],
      'a replace' => [table, 'replace', lambda do |plan|
        change = entry(plan, table)['change']
        change['actions'] = %w[delete create]
        change['after'] = change['after'].merge('name' => 'renamed')
        change['replace_paths'] = [['name']]
        plan
      end],
      'an import' => [alarm, 'import', lambda do |plan|
        entry(plan, alarm)['change']['importing'] = { 'id' => 'greeter-http-stage-Http5xxAlarm-DFfKByYbCoM3' }
        plan
      end]
    }

    cases.each do |label, (address, word, mutate)|
      result = run_gate(mutate.call(fresh_plan))

      expect(result[:exit]).to eq(1), "#{label}: expected exit 1, got #{result[:exit]}"
      line = line_for(result[:stderr], address)
      expect(line).not_to be_nil, "#{label}: no stderr line names #{address}"
      expect(line).to include(word), "#{label}: the line does not name #{word}"
    end
    replace_line = line_for(run_gate(cases['a replace'].last.call(fresh_plan))[:stderr], table)
    expect(replace_line).to include('name')
  end

  it 'fails a change, or an unknown value, of the function role',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'a-function-role-change-fails' do
    changed = update(fresh_plan, function, after: { 'role' => 'arn:aws:iam::757721680185:role/other' })
    unknown = fresh_plan
    entry(unknown, function)['change']['after'].delete('role')
    entry(unknown, function)['change']['after_unknown']['role'] = true

    [changed, unknown].each do |plan|
      result = run_gate(plan)

      expect(result[:exit]).to eq(1)
      expect(line_for(result[:stderr], function)).to include('role')
      expect(line_for(result[:stderr], function).chomp)
        .to end_with(': settings change only through apply on merge (runbook)')
    end
  end

  it 'fails turning deletion protection off and any other table change',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'any-other-table-change-fails' do
    off = update(fresh_plan, table, before: { 'deletion_protection_enabled' => true },
                                    after: { 'deletion_protection_enabled' => false })
    billing = update(fresh_plan, table, before: { 'billing_mode' => 'PAY_PER_REQUEST' },
                                        after: { 'billing_mode' => 'PROVISIONED' })

    { off => 'deletion_protection_enabled', billing => 'billing_mode' }.each do |plan, attribute|
      result = run_gate(plan)

      expect(result[:exit]).to eq(1), "#{attribute}: expected exit 1"
      expect(line_for(result[:stderr], table)).to include(attribute)
    end
  end

  it 'prints no plan value, passing or failing',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'the-gate-prints-no-plan-value' do
    plan = update(fresh_plan, function,
                  after: { 'environment' => [{ 'variables' => { 'GREETER_MARKER' => 'RELEASE-VALUE-ENV-4K7' } }] })
    update(plan, alarm, after: { 'alarm_description' => 'RELEASE-VALUE-ALARM-8P2' })
    result = run_gate(plan)
    output = result[:stdout] + result[:stderr]

    expect(result[:exit]).to eq(1)
    expect(line_for(result[:stderr], alarm)).to include('alarm_description')
    %w[RELEASE-VALUE-ENV-4K7 RELEASE-VALUE-ALARM-8P2 GREETER_MARKER greeter-http-stage-Http5xxAlarm].each do |value|
      expect(output).not_to include(value)
    end
  end
end
