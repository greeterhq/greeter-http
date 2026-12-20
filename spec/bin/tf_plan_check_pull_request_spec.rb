# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the plan-on-pull-request change (capability:
# plan-on-pull-request).
#
# bin/tf-plan-check --pull-request [--allow-stateful-destroy] PLAN_JSON prints
# a report without values (design.md D6) and fails a stateful destroy unless
# the flag is given (D4, S7). Exit 0 passes, 1 is an unapproved stateful
# destroy, 2 an unreadable plan or a usage error.
#
# Each plan is built here from spec/fixtures/tf_plan/import-only.json (read,
# not changed) with every import removed, so every resource is a no-op and
# the canary archive a read; each example changes a copy of it.
RSpec.describe 'bin/tf-plan-check --pull-request' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-plan-check') }
  let(:function) { 'module.api.aws_lambda_function.this' }
  let(:topic) { 'module.observability.aws_sns_topic.paging' }
  let(:canary) { 'module.observability.aws_synthetics_canary.health' }
  let(:alarm) { 'module.observability.aws_cloudwatch_metric_alarm.http_5xx' }
  let(:table) { 'module.counter.aws_dynamodb_table.this' }
  let(:key) { 'module.kms_key.aws_kms_key.this' }
  let(:log_group) { 'module.api.aws_cloudwatch_log_group.function' }
  let(:needs_label) { 'needs the label allow-stateful-destroy' }

  STATEFUL = {
    'aws_dynamodb_table' => 'module.counter.aws_dynamodb_table.this',
    'aws_kms_key' => 'module.kms_key.aws_kms_key.this',
    'aws_s3_bucket' => 'module.observability.aws_s3_bucket.artifacts',
    'aws_cloudwatch_log_group' => 'module.api.aws_cloudwatch_log_group.function',
    'aws_sns_topic' => 'module.observability.aws_sns_topic.paging',
    'aws_apigatewayv2_api' => 'module.api.aws_apigatewayv2_api.this'
  }.freeze
  GATE_LINE = /\Aplan-check: import \d+, add \d+, change \d+, destroy \d+\z/
  DIGEST_LINE = /\Aplan-digest: \h{64}\z/
  CHANGE_LINE = /\A[[:print:]]+: (?:create|update|delete|replace|import)(?: [[:print:]]+)?\z/

  def base_plan
    plan = JSON.parse(File.read(File.join(repo_root, 'spec', 'fixtures', 'tf_plan', 'import-only.json')))
    plan['resource_changes'].each { |change| change['change'].delete('importing') }
    plan
  end

  def run_cli(*args)
    expect(File.executable?(script)).to be(true), 'bin/tf-plan-check is missing or not executable'
    stdout, stderr, status = Open3.capture3(script, *args)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr }
  end

  def run_gate(plan, *flags)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'plan.json')
      File.write(path, JSON.generate(plan))
      run_cli('--pull-request', *flags, path)
    end
  end

  def entry(plan, address)
    plan['resource_changes'].find { |change| change['address'] == address } || raise("no #{address} in the fixture")
  end

  # Gives an entry new actions and merges before: and after: into its values.
  # Gives an entry new actions. values may hold before: and after: (merged
  # into the entry's values), unknown: (its after_unknown) and replace: (its
  # replace_paths).
  def change!(plan, address, actions, **values)
    target = entry(plan, address)['change']
    target['actions'] = actions
    target['before'] = actions == ['create'] ? nil : target['before'].merge(values.fetch(:before, {}))
    target['after'] = actions == ['delete'] ? nil : target['after'].merge(values.fetch(:after, {}))
    target['after_unknown'] = values.fetch(:unknown, {})
    target['replace_paths'] = values[:replace] if values[:replace]
    plan
  end

  # Adds a resource. values may hold before:, after: and importing:.
  def add!(plan, address, type, actions, **values)
    change = { 'actions' => actions, 'before' => values[:before], 'after' => values.fetch(:after, { 'id' => 'new' }),
               'after_unknown' => {}, 'before_sensitive' => {}, 'after_sensitive' => {} }
    change['importing'] = values[:importing] if values[:importing]
    plan['resource_changes'] << { 'address' => address, 'mode' => 'managed', 'type' => type, 'name' => 'this',
                                  'change' => change }
    plan
  end

  def digest(pairs) = Digest::SHA256.hexdigest(pairs.map { |address, action| "#{address}\t#{action}\n" }.sort.join)

  # The plan of the scenario "Changes are listed with attribute names".
  def listed_plan
    plan = change!(base_plan, function, ['update'],
                   before: { 'filename' => 'old.zip', 'source_code_hash' => 'old-hash', 'version' => '7' },
                   after: { 'filename' => 'new.zip', 'source_code_hash' => 'new-hash' }, unknown: { 'version' => true })
    change!(plan, topic, ['create'], after: { 'name' => 'paging' })
    change!(plan, canary, %w[delete create], before: { 'zip_file' => 'a.zip' }, after: { 'zip_file' => 'b.zip' },
                                             replace: [['zip_file']])
  end

  def listed_pairs = [[function, 'update'], [topic, 'create'], [canary, 'replace']]

  def update(plan, address, attribute, from, to)
    change!(plan, address, ['update'], before: { attribute => from }, after: { attribute => to })
  end

  describe 'requirement: pull request mode of the plan gate prints a report without values' do
    it 'prints the zero gate line and the digest of the empty string for a plan with no change',
       requirement: 'pull-request-mode-of-the-plan-gate-prints-a-report-without-values',
       scenario: 'a-plan-with-no-change-prints-the-empty-digest' do
      result = run_gate(base_plan)

      expect(result[:stdout]).to eq("plan-check: import 0, add 0, change 0, destroy 0\n" \
                                    "plan-digest: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n")
      expect(result[:stderr]).to eq('')
      expect(result[:exit]).to eq(0)
    end

    it 'lists each change in address order with its changed, unknown or forcing attributes, and imports',
       requirement: 'pull-request-mode-of-the-plan-gate-prints-a-report-without-values',
       scenario: 'changes-are-listed-with-attribute-names' do
      result = run_gate(listed_plan)

      expect(result[:stdout].lines.map(&:chomp)).to eq(
        ['plan-check: import 0, add 2, change 1, destroy 1',
         "#{function}: update filename, source_code_hash, version (known after apply)",
         "#{topic}: create", "#{canary}: replace zip_file", "plan-digest: #{digest(listed_pairs)}"]
      )
      expect(result[:exit]).to eq(0), result[:stderr]

      imported = add!(listed_plan, 'module.api.aws_dynamodb_table.this', 'aws_dynamodb_table', ['no-op'],
                      before: { 'id' => 'table' }, after: { 'id' => 'table' }, importing: { 'id' => 'table' })
      lines = run_gate(imported)[:stdout].lines.map(&:chomp)
      expect(lines).to include('module.api.aws_dynamodb_table.this: import')
      expect(lines.first).to start_with('plan-check: import 1,')
    end

    it 'digests only the sorted address and action pairs',
       requirement: 'pull-request-mode-of-the-plan-gate-prints-a-report-without-values',
       scenario: 'the-digest-covers-sorted-address-and-action-pairs' do
      other = change!(base_plan, function, ['update'], before: { 'memory_size' => 128 },
                                                       after: { 'memory_size' => 256 })
      change!(other, topic, ['create'], after: { 'name' => 'other-name' })
      change!(other, canary, %w[delete create], before: { 'name' => 'a' }, after: { 'name' => 'b' },
                                                replace: [['name']])
      other['resource_changes'].reverse!
      third = change!(listed_plan, alarm, ['delete'])

      digests = [listed_plan, other, third].map { |plan| run_gate(plan)[:stdout][/^plan-digest: (\h{64})$/, 1] }
      expect(digests[0]).to eq(digest(listed_pairs))
      expect(digests[1]).to eq(digests[0])
      expect(digests[2]).not_to be_nil
      expect(digests[2]).not_to eq(digests[0])
    end

    it 'prints no value from before, after or the sensitive maps',
       requirement: 'pull-request-mode-of-the-plan-gate-prints-a-report-without-values',
       scenario: 'no-plan-value-is-printed' do
      markers = %w[PR-VALUE-ENV-4K7 PR-VALUE-ALARM-8P2 PR-VALUE-BEFORE-1Q3 PR-VALUE-SENS-5W1 PR-VALUE-SENS-6E2]
      plan = change!(base_plan, function, ['update'],
                     before: { 'environment' => [{ 'variables' => { 'A' => markers[2] } }] },
                     after: { 'environment' => [{ 'variables' => { 'A' => markers[0] } }] })
      update(plan, alarm, 'alarm_description', markers[2], markers[1])
      entry(plan, alarm)['change'].merge!('before_sensitive' => { 'alarm_description' => markers[3] },
                                          'after_sensitive' => { 'alarm_description' => markers[4] })
      result = run_gate(plan)

      expect(result[:stdout]).to include('plan-digest:')
      expect(markers.select { |value| (result[:stdout] + result[:stderr]).include?(value) }).to eq([])
    end

    it 'prints control characters in addresses and attribute names as ?',
       requirement: 'pull-request-mode-of-the-plan-gate-prints-a-report-without-values',
       scenario: 'names-are-made-printable' do
      address = "module.api.aws_cloudwatch_metric_alarm.a\nb\e[31m"
      attribute = "thr\neshold\e"
      plan = add!(base_plan, address, 'aws_cloudwatch_metric_alarm', ['update'],
                  before: { attribute => 1 }, after: { attribute => 2 })
      result = run_gate(plan)
      lines = result[:stdout].lines.map(&:chomp)

      expect(result[:exit]).to eq(0), result[:stderr]
      expect(lines).to include('module.api.aws_cloudwatch_metric_alarm.a?b?[31m: update thr?eshold?')
      expect(lines.first).to match(GATE_LINE)
      expect(lines.last).to match(DIGEST_LINE)
      expect(lines[1...-1]).to all(match(CHANGE_LINE))
    end

    it 'exits 2 with one line on stderr for bad input and bad flags',
       requirement: 'pull-request-mode-of-the-plan-gate-prints-a-report-without-values',
       scenario: 'bad-input-and-bad-flags-exit-2' do
      # The mode must exist, so that exit 2 below means bad input, not an unknown mode.
      expect(run_gate(base_plan)[:exit]).to eq(0)

      Dir.mktmpdir do |dir|
        good = File.join(dir, 'good.json')
        File.write(good, JSON.generate(base_plan))
        File.write(File.join(dir, 'bad.json'), 'not json PR-VALUE-BAD-2K8')
        File.write(File.join(dir, 'empty.json'), '{"format_version":"1.2"}')
        cases = {
          'a missing file' => ['--pull-request', File.join(dir, 'missing.json')],
          'a file that is not JSON' => ['--pull-request', File.join(dir, 'bad.json')],
          'no resource_changes list' => ['--pull-request', File.join(dir, 'empty.json')],
          'the flag with --release' => ['--release', '--allow-stateful-destroy', good],
          'the flag with --shared' => ['--shared', '--allow-stateful-destroy', good],
          'the flag without a mode' => ['--allow-stateful-destroy', good],
          'two paths' => ['--pull-request', good, good]
        }
        cases.each do |name, args|
          result = run_cli(*args)
          expect(result[:exit]).to eq(2), "#{name}: exit #{result[:exit]}"
          expect(result[:stdout]).to eq(''), name
          expect(result[:stderr].lines.size).to eq(1), "#{name}: #{result[:stderr]}"
          expect(result[:stderr]).to match(/\A(?:plan-check:|usage:)/), name
          expect(result[:stderr]).not_to include('PR-VALUE-BAD-2K8')
        end
      end
    end
  end

  describe 'requirement: a stateful destroy fails unless an admin or maintainer approved it' do
    it 'fails a delete or replace of each stateful type with one line per resource',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'deleting-or-replacing-a-stateful-type-fails' do
      STATEFUL.each do |type, address|
        { 'delete' => ['delete'], 'replace' => %w[delete create] }.each do |word, actions|
          plan = change!(base_plan, address, actions, after: { 'name' => 'renamed' },
                                                      replace: (actions.size > 1 ? [['name']] : nil))
          result = run_gate(plan)

          expect(result[:exit]).to eq(1), "#{word} of #{type}: exit #{result[:exit]}"
          expect(result[:stdout]).to match(/^plan-check: /).and match(/^plan-digest: \h{64}$/)
          expect(result[:stderr].lines).to eq(["#{address}: #{word} of #{type} #{needs_label}\n"]), "#{word} of #{type}"
        end
      end
    end

    it 'passes other changes to stateful types and deletes of stateless types',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'other-changes-to-stateful-types-and-stateless-deletes-pass' do
      plan = update(base_plan, table, 'deletion_protection_enabled', false, true)
      update(plan, log_group, 'retention_in_days', 30, 7)
      add!(plan, 'module.observability.aws_s3_bucket.extra', 'aws_s3_bucket', ['create'])
      change!(plan, alarm, ['delete'])
      change!(plan, 'module.observability.aws_s3_bucket_lifecycle_configuration.artifacts', ['delete'])
      result = run_gate(plan)

      expect(result[:stdout]).to include('plan-digest:')
      expect(result[:exit]).to eq(0), result[:stderr]
      expect(result[:stderr]).to eq('')
    end

    it 'fails turning off deletion protection, point-in-time recovery or a KMS key, unless the flag is given',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'turning-off-protection-counts-as-a-stateful-destroy' do
      pitr_on = [{ 'enabled' => true }]
      cases = [[table, 'aws_dynamodb_table', 'deletion_protection_enabled', true, false],
               [table, 'aws_dynamodb_table', 'point_in_time_recovery', pitr_on, [{ 'enabled' => false }]],
               [table, 'aws_dynamodb_table', 'point_in_time_recovery', pitr_on, []],
               [key, 'aws_kms_key', 'is_enabled', true, false]]

      cases.each do |address, type, attribute, from, to|
        off = run_gate(update(base_plan, address, attribute, from, to))
        expect(off[:exit]).to eq(1), "#{attribute} #{to.inspect}: exit #{off[:exit]}"
        expect(off[:stderr].lines).to eq(["#{address}: update of #{type} turns off #{attribute} and #{needs_label}\n"])
        expect(run_gate(update(base_plan, address, attribute, from, to), '--allow-stateful-destroy')[:exit]).to eq(0)
        expect(run_gate(update(base_plan, address, attribute, to, from))[:exit]).to eq(0), "#{attribute} turned on"
      end
      expect(run_gate(update(base_plan, log_group, 'retention_in_days', 30, 1))[:exit]).to eq(0)
      expect(run_gate(update(base_plan, key, 'policy', 'fixture-policy-a', 'fixture-policy-b'))[:exit]).to eq(0)
    end

    it 'passes a stateful destroy with --allow-stateful-destroy and prints the same report',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'the-approval-flag-passes-a-stateful-destroy' do
      plan = change!(base_plan, table, ['delete'])
      change!(plan, key, %w[delete create], after: { 'name' => 'renamed' }, replace: [['name']])
      without_flag = run_gate(plan)
      with_flag = run_gate(plan, '--allow-stateful-destroy')

      expect(with_flag[:exit]).to eq(0), with_flag[:stderr]
      expect(with_flag[:stderr]).to eq('')
      expect(with_flag[:stdout]).to include('plan-digest:')
      expect(with_flag[:stdout]).to eq(without_flag[:stdout])
    end
  end
end
