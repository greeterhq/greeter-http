# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the adopt-terraform change (capability: terraform-cutover).
#
# bin/tf-plan-check PLAN_JSON reads `terraform show -json` output (design.md
# D6). Exit 0: imports and the two allowed updates only. Exit 1: the gate
# fails, one line per change on stderr. Exit 2: the input cannot be read.
#
# spec/fixtures/tf_plan/import-only.json is a plan that imports the 33
# resources of design.md D3 and reads the canary's archive_file; each example
# changes a copy of it.
RSpec.describe 'bin/tf-plan-check' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-plan-check') }
  let(:base_plan) { JSON.parse(File.read(File.join(repo_root, 'spec', 'fixtures', 'tf_plan', 'import-only.json'))) }
  let(:lambda_address) { 'module.api.aws_lambda_function.this' }
  let(:canary_address) { 'module.observability.aws_synthetics_canary.health' }
  let(:package_hash) { 'q2vQb1n0yS7k0W0gAqv1Xz3m8b4cU5r6t7y8u9i0o1E=' }

  def run_gate(plan_or_path)
    expect(File.executable?(script)).to be(true), 'bin/tf-plan-check is missing or not executable'
    Dir.mktmpdir do |dir|
      path = plan_or_path
      unless plan_or_path.is_a?(String)
        path = File.join(dir, 'plan.json')
        File.write(path, JSON.generate(plan_or_path))
      end
      stdout, stderr, status = Open3.capture3(script, path)
      { exit: status.exitstatus, stdout: stdout, stderr: stderr }
    end
  end

  def entry(plan, address)
    plan['resource_changes'].find { |change| change['address'] == address } || raise("no #{address} in the fixture")
  end

  # Turns an imported entry into an in-place update. `change` takes before: and
  # after: (merged into the entry's values) and optionally after_unknown:,
  # before_sensitive: and after_sensitive:.
  def update(plan, address, **change)
    target = entry(plan, address)['change']
    target['actions'] = ['update']
    target['before'] = target['before'].merge(change.fetch(:before))
    target['after'] = target['after'].merge(change.fetch(:after))
    %i[after_unknown before_sensitive after_sensitive].each { |key| target[key.to_s] = change.fetch(key, {}) }
    plan
  end

  def allowed_updates(plan)
    update(plan, lambda_address,
           before: { 'filename' => nil, 'source_code_hash' => nil, 'memory_size' => 256 },
           after: { 'filename' => '/repo/tmp/lambda-v0.5.32.zip', 'source_code_hash' => package_hash,
                    'memory_size' => 256 },
           after_unknown: { 'last_modified' => true, 'version' => true, 'qualified_arn' => true })
    update(plan, canary_address,
           before: { 'zip_file' => nil },
           after: { 'zip_file' => '.terraform/modules/observability/modules/observability/.canary-0123456789ab.zip' })
  end

  def new_resource(plan, address, actions, importing: false)
    change = { 'actions' => actions, 'before' => (importing ? { 'id' => 'new' } : nil), 'after' => { 'id' => 'new' },
               'after_unknown' => {}, 'before_sensitive' => false, 'after_sensitive' => {} }
    change['importing'] = { 'id' => 'new' } if importing
    plan['resource_changes'] << { 'address' => address, 'mode' => 'managed', 'type' => address.split('.')[-2],
                                  'name' => address.split('.').last, 'change' => change }
    plan
  end

  it 'passes an import-only plan and prints its summary',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'an-import-only-plan-passes' do
    result = run_gate(base_plan)

    expect(result[:stdout]).to include('plan-check: import 33, add 0, change 0, destroy 0')
    expect(result[:exit]).to eq(0), result[:stderr]
  end

  it 'passes the Lambda code update and the canary zip_file update',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'the-two-allowed-updates-pass' do
    result = run_gate(allowed_updates(base_plan))

    expect(result[:stdout]).to include('plan-check: import 33, add 0, change 2, destroy 0')
    expect(result[:exit]).to eq(0), result[:stderr]
  end

  it 'fails a create and names it',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'a-create-fails-and-is-named' do
    plan = new_resource(base_plan, 'module.observability.aws_sns_topic_subscription.email[0]', ['create'])
    result = run_gate(plan)

    expect(result[:exit]).to eq(1)
    expect(result[:stderr]).to match(/module\.observability\.aws_sns_topic_subscription\.email\[0\].*create/)
  end

  it 'fails a destroy and names it',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'a-destroy-fails-and-is-named' do
    change = entry(base_plan, 'module.observability.aws_cloudwatch_dashboard.slo')['change']
    change.delete('importing')
    change['actions'] = ['delete']
    change['after'] = nil
    result = run_gate(base_plan)

    expect(result[:exit]).to eq(1)
    expect(result[:stderr]).to match(/module\.observability\.aws_cloudwatch_dashboard\.slo.*delete/)
  end

  it 'fails a replacement of an imported resource and names what forces it',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'a-replacement-fails-even-for-an-imported-resource' do
    change = entry(base_plan, 'module.counter.aws_dynamodb_table.this')['change']
    change['actions'] = %w[delete create]
    change['after'] = change['after'].merge('hash_key' => 'GUEST')
    change['replace_paths'] = [['hash_key']]
    result = run_gate(base_plan)

    expect(result[:exit]).to eq(1)
    expect(result[:stderr]).to match(/module\.counter\.aws_dynamodb_table\.this.*replace.*hash_key/)
  end

  it 'fails any other update and names each resource with its attributes',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'any-other-update-fails-and-names-its-attributes' do
    plan = update(base_plan, lambda_address,
                  before: { 'memory_size' => 256, 'source_code_hash' => nil },
                  after: { 'memory_size' => 512, 'source_code_hash' => package_hash })
    update(plan, canary_address,
           before: { 'zip_file' => nil, 'run_config' => [{ 'timeout_in_seconds' => 60, 'memory_in_mb' => 960 }] },
           after: { 'zip_file' => 'canary.zip',
                    'run_config' => [{ 'timeout_in_seconds' => 60, 'memory_in_mb' => 1024 }] })
    result = run_gate(plan)

    expect(result[:exit]).to eq(1)
    lambda_line = result[:stderr].lines.find { |line| line.include?(lambda_address) }
    canary_line = result[:stderr].lines.find { |line| line.include?(canary_address) }
    expect(lambda_line).to include('memory_size')
    expect(canary_line).to include('run_config')
  end

  it 'fails an update of another resource type whose only difference is known after apply',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'any-other-update-fails-and-names-its-attributes' do
    alarm_address = 'module.observability.aws_cloudwatch_metric_alarm.http_5xx'
    plan = update(base_plan, alarm_address,
                  before: { 'threshold' => 0.05 }, after: {}, after_unknown: { 'threshold' => true })
    result = run_gate(plan)

    expect(result[:exit]).to eq(1)
    expect(result[:stderr].lines).to include(a_string_including(alarm_address))
  end

  it 'never prints a before or after value, sensitive or not',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'gate-output-holds-no-attribute-values' do
    plan = update(base_plan, lambda_address,
                  before: { 'environment' => [{ 'variables' => { 'GREETER_MARKER' => 'PLAN-VALUE-BEFORE-7Q2' } }] },
                  after: { 'environment' => [{ 'variables' => { 'GREETER_MARKER' => 'PLAN-VALUE-AFTER-9Z4' } }] },
                  before_sensitive: { 'environment' => [{ 'variables' => true }] },
                  after_sensitive: { 'environment' => [{ 'variables' => true }] })
    plan = new_resource(plan, 'module.observability.aws_sns_topic_subscription.email[0]', ['no-op'], importing: true)
    update(plan, 'module.observability.aws_sns_topic_subscription.email[0]',
           before: { 'endpoint' => 'PLAN-ENDPOINT-BEFORE-3K8' },
           after: { 'endpoint' => 'PLAN-ENDPOINT-AFTER-5M1' },
           before_sensitive: { 'endpoint' => true }, after_sensitive: { 'endpoint' => true })
    result = run_gate(plan)
    output = result[:stdout] + result[:stderr]

    expect(result[:exit]).to eq(1)
    expect(result[:stderr]).to match(/#{Regexp.escape(lambda_address)}.*environment/)
    expect(result[:stderr]).to match(/aws_sns_topic_subscription\.email\[0\].*endpoint/)
    %w[PLAN-VALUE-BEFORE-7Q2 PLAN-VALUE-AFTER-9Z4 PLAN-ENDPOINT-BEFORE-3K8 PLAN-ENDPOINT-AFTER-5M1
       fixture-id-].each do |value|
      expect(output).not_to include(value)
    end
  end

  it 'prints the planned Lambda source_code_hash',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'the-planned-package-hash-is-printed' do
    result = run_gate(allowed_updates(base_plan))

    expect(result[:stdout]).to include("plan-check: lambda source_code_hash #{package_hash}")
    expect(result[:exit]).to eq(0), result[:stderr]
  end

  it 'exits 2 with one line and no summary for unreadable input',
     requirement: 'the-plan-gate-allows-only-imports-and-two-known-updates',
     scenario: 'unreadable-plan-input-fails' do
    Dir.mktmpdir do |dir|
      not_json = File.join(dir, 'not.json')
      File.write(not_json, '{"resource_changes": [')
      no_changes = File.join(dir, 'empty.json')
      File.write(no_changes, JSON.generate('format_version' => '1.2'))

      [File.join(dir, 'missing.json'), not_json, no_changes].each do |path|
        result = run_gate(path)
        expect(result[:exit]).to eq(2), "#{File.basename(path)}: #{result[:stderr]}"
        expect(result[:stderr].lines.size).to eq(1), "#{File.basename(path)}: #{result[:stderr]}"
        expect(result[:stdout]).not_to include('plan-check: import')
      end
    end
  end
end
