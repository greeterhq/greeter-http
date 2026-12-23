# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

# Helpers of spec/policy/plan_policy_spec.rb (plan-policies, tasks.md 1.2).
#
# Builds the plan JSON that `terraform show -json` writes, only as far as the
# policies read it: resource_changes with an address, a mode, a type and a
# change with actions, before, after and after_unknown. It runs conftest on it
# with the policies of policy/plan.
#
# conftest 0.71.1 needs HOME and XDG_DATA_HOME (design.md of
# policy-on-pull-request, D4), so each run gets a new empty directory for both.
# PLAN_POLICY_DIR names another policy directory, for trying the examples on a
# candidate; it is not set in CI.
module PolicyPlan # rubocop:disable Metrics/ModuleLength
  REPO_ROOT = File.expand_path('../..', __dir__)
  POLICY_DIR = ENV.fetch('PLAN_POLICY_DIR', File.join(REPO_ROOT, 'policy', 'plan'))

  KEY_ARN = 'arn:aws:kms:eu-west-2:111111111111:key/example'
  ADMIN_ARNS = %w[
    arn:aws:iam::aws:policy/AdministratorAccess
    arn:aws:iam::aws:policy/PowerUserAccess
    arn:aws:iam::aws:policy/IAMFullAccess
  ].freeze
  ATTACHMENT_TYPES = %w[
    aws_iam_role_policy_attachment aws_iam_user_policy_attachment
    aws_iam_group_policy_attachment aws_iam_policy_attachment
  ].freeze
  CARRIERS = %i[role_policy iam_policy user_policy group_policy inline_policy].freeze
  RULE_IDS = %w[
    dynamodb-deletion-protection dynamodb-point-in-time-recovery dynamodb-sse-enabled kms-key-rotation
    log-group-retention log-group-kms-key iam-wildcard-resource iam-not-action-or-resource iam-admin-managed-policy
    iam-broad-resource
  ].freeze
  TABLE = 'module.counter.aws_dynamodb_table.this'
  KEY = 'module.kms_key.aws_kms_key.this'
  LOG_GROUP = 'module.api.aws_cloudwatch_log_group.access'
  TRUST = JSON.generate('Version' => '2012-10-17', 'Statement' => [
                          { 'Effect' => 'Allow', 'Principal' => { 'Service' => 'lambda.amazonaws.com' },
                            'Action' => 'sts:AssumeRole' }
                        ])

  # What one run of conftest gave: the exit code, the sorted failure messages
  # of its JSON output, and both streams as text.
  Result = Struct.new(:exit, :messages, :stdout, :stderr) do
    def output = "#{stdout}#{stderr}"
  end

  module_function

  # One resource change as terraform show -json prints it.
  def change(address, type, after, unknown: {}, actions: ['no-op'])
    before = actions == ['create'] ? nil : after
    { 'address' => address, 'mode' => 'managed', 'type' => type,
      'change' => { 'actions' => actions, 'before' => before,
                    'after' => actions == ['delete'] ? nil : after, 'after_unknown' => unknown } }
  end

  def plan(*changes) = { 'format_version' => '1.2', 'resource_changes' => changes.flatten }

  def protected_table
    { 'deletion_protection_enabled' => true, 'point_in_time_recovery' => [{ 'enabled' => true }],
      'server_side_encryption' => [{ 'enabled' => true }] }
  end

  def good_log_group = { 'retention_in_days' => 14, 'kms_key_id' => KEY_ARN }

  def table(after = protected_table, address: TABLE, **) = change(address, 'aws_dynamodb_table', after, **)

  def key(after = { 'enable_key_rotation' => true }, address: KEY, **) = change(address, 'aws_kms_key', after, **)

  def log_group(after = good_log_group, address: LOG_GROUP, **) = change(address, 'aws_cloudwatch_log_group', after, **)

  def attachment(type, arn, address:, **) = change(address, type, { 'policy_arn' => arn }, **)

  # An IAM policy document as the JSON string a policy attribute holds.
  def document(statements) = JSON.generate('Version' => '2012-10-17', 'Statement' => statements)

  def allow(action, resource) = { 'Effect' => 'Allow', 'Action' => action, 'Resource' => resource }

  # The resource that holds an identity policy, for each of the five carriers.
  # An unknown policy has a nil value and is marked in after_unknown.
  def carrier(kind, address, policy, unknown: false, actions: ['no-op'])
    marks = unknown ? { 'policy' => true } : {}
    case kind
    when :role_policy
      change(address, 'aws_iam_role_policy', { 'name' => 'p', 'role' => 'r', 'policy' => policy }, unknown: marks,
                                                                                                   actions: actions)
    when :iam_policy
      change(address, 'aws_iam_policy', { 'name' => 'p', 'policy' => policy }, unknown: marks, actions: actions)
    when :user_policy
      change(address, 'aws_iam_user_policy', { 'name' => 'p', 'user' => 'u', 'policy' => policy }, unknown: marks,
                                                                                                   actions: actions)
    when :group_policy
      change(address, 'aws_iam_group_policy', { 'name' => 'p', 'group' => 'g', 'policy' => policy }, unknown: marks,
                                                                                                     actions: actions)
    when :inline_policy
      after = { 'name' => 'r', 'assume_role_policy' => TRUST,
                'inline_policy' => [{ 'name' => 'p', 'policy' => policy }] }
      change(address, 'aws_iam_role', after, unknown: unknown ? { 'inline_policy' => [{ 'policy' => true }] } : {},
                                             actions: actions)
    else raise ArgumentError, "unknown carrier #{kind}"
    end
  end

  # A plan in which every one of the ten rules is broken once, for the
  # addresses given, so a run names every rule id.
  def every_rule_broken(log_group_address: LOG_GROUP)
    broken_policy = document([allow('s3:GetObject', '*'), allow('s3:GetObject', 'arn:*'),
                              { 'Effect' => 'Allow', 'NotAction' => 'iam:*', 'Resource' => 'arn:aws:s3:::example' }])
    plan(
      table({ 'deletion_protection_enabled' => false, 'point_in_time_recovery' => [], 'server_side_encryption' => [] }),
      key({ 'enable_key_rotation' => false }),
      log_group({ 'retention_in_days' => 0, 'kms_key_id' => nil }, address: log_group_address),
      carrier(:role_policy, 'module.api.aws_iam_role_policy.broken', broken_policy),
      attachment('aws_iam_role_policy_attachment', ADMIN_ARNS.first,
address: 'module.api.aws_iam_role_policy_attachment.admin')
    )
  end

  def conftest_env(home) = { 'PATH' => ENV.fetch('PATH'), 'HOME' => home, 'XDG_DATA_HOME' => home }

  # Runs conftest with a new empty HOME. The block gets the temporary
  # directory, and returns the arguments.
  def run_conftest
    Dir.mktmpdir do |dir|
      home = File.join(dir, 'home')
      Dir.mkdir(home)
      out, err, status = Open3.capture3(conftest_env(home), 'conftest', *yield(dir), unsetenv_others: true)
      [out, err, status.exitstatus]
    end
  rescue Errno::ENOENT
    raise 'conftest is not on PATH; run: brew install conftest'
  end

  # conftest test --policy policy/plan --output json on the plan.
  def evaluate(plan_hash)
    out, err, status = run_conftest do |dir|
      path = File.join(dir, 'plan.json')
      File.write(path, JSON.generate(plan_hash))
      ['test', '--policy', POLICY_DIR, '--output', 'json', path]
    end
    Result.new(status, messages_of(out), out, err)
  end

  # conftest verify --policy policy/plan.
  def verify
    out, err, status = run_conftest { ['verify', '--policy', POLICY_DIR] }
    Result.new(status, [], out, err)
  end

  def messages_of(json)
    JSON.parse(json).flat_map { |entry| Array(entry['failures']).map { |failure| failure['msg'] } }.sort
  rescue JSON::ParserError
    []
  end
end
