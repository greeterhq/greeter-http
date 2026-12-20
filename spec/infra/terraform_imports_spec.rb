# frozen_string_literal: true

require 'spec_helper'
require 'json'

# Red tests for the adopt-terraform change (capability: terraform-stack).
#
# Import blocks cannot run under the mock provider without an override per
# target, and a Terraform test cannot see whether a plan imports, so import
# coverage is checked here by reading imports.tf, the tfvars and the
# inventory. The 33 addresses and the unmanaged entries are the fixed lists of
# design.md D3.
RSpec.describe 'Terraform import coverage' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:tf_root) { File.join(repo_root, 'infra', 'terraform', 'greeter-http') }
  let(:imports_path) { File.join(tf_root, 'imports.tf') }

  basic = 'arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole'
  xray = 'arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess'

  ADDRESSES = [
    'module.kms_key.aws_kms_key.this',
    'module.counter.aws_dynamodb_table.this',
    'module.api.aws_iam_role.this',
    'module.api.aws_iam_role_policy.data',
    'module.api.aws_iam_role_policy.tracing',
    %(module.api.aws_iam_role_policy_attachment.managed["#{basic}"]),
    %(module.api.aws_iam_role_policy_attachment.managed["#{xray}"]),
    'module.api.aws_cloudwatch_log_group.function',
    'module.api.aws_lambda_function.this',
    'module.api.aws_cloudwatch_log_group.access',
    'module.api.aws_apigatewayv2_api.this',
    'module.api.aws_apigatewayv2_integration.this["POST /greetings"]',
    'module.api.aws_apigatewayv2_route.this["POST /greetings"]',
    'module.api.aws_apigatewayv2_stage.default',
    'module.api.aws_lambda_permission.api',
    'module.observability.aws_sns_topic.paging',
    'module.observability.aws_cloudwatch_metric_alarm.http_5xx',
    'module.observability.aws_cloudwatch_metric_alarm.http_latency_p95',
    'module.observability.aws_cloudwatch_metric_alarm.fast_burn_long',
    'module.observability.aws_cloudwatch_metric_alarm.fast_burn_short',
    'module.observability.aws_cloudwatch_metric_alarm.slow_burn_long',
    'module.observability.aws_cloudwatch_metric_alarm.slow_burn_short',
    'module.observability.aws_cloudwatch_metric_alarm.canary_success',
    'module.observability.aws_cloudwatch_composite_alarm.fast_burn_page',
    'module.observability.aws_cloudwatch_composite_alarm.slow_burn_ticket',
    'module.observability.aws_cloudwatch_dashboard.slo',
    'module.observability.aws_s3_bucket.artifacts',
    'module.observability.aws_s3_bucket_server_side_encryption_configuration.artifacts',
    'module.observability.aws_s3_bucket_public_access_block.artifacts',
    'module.observability.aws_s3_bucket_lifecycle_configuration.artifacts',
    'module.observability.aws_iam_role.canary',
    'module.observability.aws_iam_role_policy.canary',
    'module.observability.aws_synthetics_canary.health'
  ].freeze

  # Inventory entries that are not imported, with the reason (design.md D3).
  UNMANAGED = {
    'bucket.ownership' => 'S3 default BucketOwnerEnforced; no module manages it and nothing changes it',
    'bucket.versioning' => 'versioning was never enabled, so there is nothing to adopt',
    'bucket.policy' => 'the bucket has no policy',
    'topic.Policy' => 'the default topic access policy, read as an attribute of aws_sns_topic',
    'canary.EngineArn' => 'the Lambda function Synthetics creates and deletes for the canary',
    'canary.Code.SourceLocationArn' => 'the Lambda layer Synthetics creates and deletes for the canary'
  }.freeze

  # Inventory entries that describe an imported resource, by the address that
  # adopts them. Entries that are attributes of a resource point at it.
  COVERED = {
    'kms_key' => 'module.kms_key.aws_kms_key.this',
    'kms_policy' => 'module.kms_key.aws_kms_key.this',
    'kms_rotation' => 'module.kms_key.aws_kms_key.this',
    'kms_tags' => 'module.kms_key.aws_kms_key.this',
    'table' => 'module.counter.aws_dynamodb_table.this',
    'table_ttl' => 'module.counter.aws_dynamodb_table.this',
    'table_backups' => 'module.counter.aws_dynamodb_table.this',
    'table_tags' => 'module.counter.aws_dynamodb_table.this',
    'function' => 'module.api.aws_lambda_function.this',
    'function_tags' => 'module.api.aws_lambda_function.this',
    'function_policy' => 'module.api.aws_lambda_permission.api',
    'api' => 'module.api.aws_apigatewayv2_api.this',
    'routes' => 'module.api.aws_apigatewayv2_route.this["POST /greetings"]',
    'integrations' => 'module.api.aws_apigatewayv2_integration.this["POST /greetings"]',
    'stage' => 'module.api.aws_apigatewayv2_stage.default',
    'log_groups' => 'module.api.aws_cloudwatch_log_group.function',
    'roles' => 'module.api.aws_iam_role.this',
    'topic' => 'module.observability.aws_sns_topic.paging',
    'topic_tags' => 'module.observability.aws_sns_topic.paging',
    'topic_subscriptions' => 'module.observability.aws_sns_topic.paging',
    'alarms' => 'module.observability.aws_cloudwatch_metric_alarm.http_5xx',
    'alarm_tags' => 'module.observability.aws_cloudwatch_metric_alarm.http_5xx',
    'dashboard' => 'module.observability.aws_cloudwatch_dashboard.slo',
    'bucket.name' => 'module.observability.aws_s3_bucket.artifacts',
    'bucket.tagging' => 'module.observability.aws_s3_bucket.artifacts',
    'bucket.encryption' => 'module.observability.aws_s3_bucket_server_side_encryption_configuration.artifacts',
    'bucket.public_access_block' => 'module.observability.aws_s3_bucket_public_access_block.artifacts',
    'bucket.lifecycle' => 'module.observability.aws_s3_bucket_lifecycle_configuration.artifacts',
    'canary' => 'module.observability.aws_synthetics_canary.health'
  }.freeze

  # Entries that describe the inventory itself, not a resource.
  META = %w[stack resources].freeze

  def inventory(environment)
    JSON.parse(File.read(File.join(repo_root, 'infra', 'terraform', 'inventory', "greeter-http-#{environment}.json")))
  end

  # [[to, id expression], ...] from imports.tf.
  def import_blocks
    expect(File.exist?(imports_path)).to be(true), 'infra/terraform/greeter-http/imports.tf is missing'
    File.read(imports_path).scan(/^import\s*\{(.*?)^\}/m).map do |(body)|
      [body[/^\s*to\s*=\s*(.+?)\s*$/, 1], body[/^\s*id\s*=\s*(.+?)\s*$/, 1]]
    end
  end

  # String, number and list-of-string values of a tfvars file, by name.
  def tfvars(environment)
    path = File.join(tf_root, "#{environment}.tfvars")
    expect(File.exist?(path)).to be(true), "infra/terraform/greeter-http/#{environment}.tfvars is missing"
    text = File.read(path)
    values = {}
    text.scan(/^(\w+)\s*=\s*"((?:[^"\\]|\\.)*)"\s*$/) { |name, value| values[name] = value.gsub('\\"', '"') }
    text.scan(/^(\w+)\s*=\s*\[(.*?)\]/m) { |name, list| values[name] = list.scan(/"([^"]*)"/).flatten }
    values
  end

  def resolve(expression, values)
    reference = lambda do |name, index|
      value = values.fetch(name) { raise KeyError, "tfvars has no #{name}" }
      index ? value.fetch(index.to_i) : value
    end
    if (match = expression.match(/\Avar\.(\w+)(?:\[(\d+)\])?\z/))
      reference.call(match[1], match[2])
    else
      expression.delete_prefix('"').delete_suffix('"').gsub(/\$\{var\.(\w+)(?:\[(\d+)\])?\}/) do
        reference.call(Regexp.last_match(1), Regexp.last_match(2))
      end
    end
  end

  # Metric alarm resource name => its logical id in the deleted SAM template.
  METRIC_ALARMS = {
    'http_5xx' => 'Http5xxAlarm', 'http_latency_p95' => 'HttpLatencyP95Alarm',
    'fast_burn_long' => 'FastBurn1hAlarm', 'fast_burn_short' => 'FastBurn5mAlarm',
    'slow_burn_long' => 'SlowBurn6hAlarm', 'slow_burn_short' => 'SlowBurn30mAlarm',
    'canary_success' => 'CanarySuccessAlarm'
  }.freeze

  BUCKET_TYPES = %w[aws_s3_bucket aws_s3_bucket_server_side_encryption_configuration
                    aws_s3_bucket_public_access_block aws_s3_bucket_lifecycle_configuration].freeze

  def physical_ids(inv) = inv['resources'].to_h { |r| [r['LogicalResourceId'], r['PhysicalResourceId']] }

  # Ids of the key, the table and the function role with its policies.
  def data_and_role_ids(inv)
    role = inv['function']['Role'].split('/').last
    ids = {
      ADDRESSES[0] => inv['kms_key']['KeyId'],
      ADDRESSES[1] => inv['table']['TableName'],
      ADDRESSES[2] => role,
      ADDRESSES[3] => "#{role}:GreeterFunctionRolePolicy0",
      ADDRESSES[4] => "#{role}:GreeterFunctionRolePolicy1"
    }
    inv['roles'].fetch(role)['attached_policies'].each do |policy|
      arn = policy['PolicyArn']
      ids[%(module.api.aws_iam_role_policy_attachment.managed["#{arn}"])] = "#{role}/#{arn}"
    end
    ids
  end

  # Ids of the function and its log groups.
  def function_ids(inv)
    log_groups = inv['log_groups'].keys
    function = inv['function']['FunctionName']
    {
      ADDRESSES[7] => log_groups.find { |name| name.start_with?('/aws/lambda/') },
      ADDRESSES[8] => function,
      ADDRESSES[9] => log_groups.find { |name| name.start_with?('/aws/apigateway/') },
      ADDRESSES[14] => "#{function}/#{inv['function_policy']['Statement'][0]['Sid']}"
    }
  end

  # Ids of the API and its parts.
  def api_ids(inv)
    api = inv['api']['ApiId']
    {
      ADDRESSES[10] => api,
      ADDRESSES[11] => "#{api}/#{inv['integrations'][0]['IntegrationId']}",
      ADDRESSES[12] => "#{api}/#{inv['routes'][0]['RouteId']}",
      ADDRESSES[13] => "#{api}/#{inv['stage']['StageName']}"
    }
  end

  # Ids of the topic, the alarms, the dashboard, the bucket and the canary.
  def observability_ids(inv)
    physical = physical_ids(inv)
    canary_role = physical.fetch('CanaryRole')
    prefix = 'module.observability'
    ids = {
      ADDRESSES[15] => inv['topic']['TopicArn'],
      "#{prefix}.aws_cloudwatch_composite_alarm.fast_burn_page" => physical.fetch('FastBurnPageAlarm'),
      "#{prefix}.aws_cloudwatch_composite_alarm.slow_burn_ticket" => physical.fetch('SlowBurnTicketAlarm'),
      "#{prefix}.aws_cloudwatch_dashboard.slo" => physical.fetch('SloDashboard'),
      "#{prefix}.aws_iam_role.canary" => canary_role,
      "#{prefix}.aws_iam_role_policy.canary" => "#{canary_role}:canary-permissions",
      "#{prefix}.aws_synthetics_canary.health" => physical.fetch('HealthCanary')
    }
    METRIC_ALARMS.each do |name, logical|
      ids["#{prefix}.aws_cloudwatch_metric_alarm.#{name}"] = physical.fetch(logical)
    end
    BUCKET_TYPES.each { |type| ids["#{prefix}.#{type}.artifacts"] = physical.fetch('CanaryArtifactsBucket') }
    ids
  end

  # The import id of every address, from the environment's inventory.
  def expected_ids(environment)
    inv = inventory(environment)
    data_and_role_ids(inv).merge(function_ids(inv), api_ids(inv), observability_ids(inv))
  end

  # Every entry of the inventory: its top-level keys, the keys of bucket, and
  # the canary entries that point at resources Synthetics owns.
  def inventory_entries(environment)
    inv = inventory(environment)
    top = inv.keys - %w[bucket]
    top + inv['bucket'].keys.map { |key| "bucket.#{key}" } +
      ['topic.Policy', 'canary.EngineArn', 'canary.Code.SourceLocationArn']
  end

  it 'imports exactly the 33 module resources, each once',
     requirement: 'every-live-resource-is-adopted-by-exactly-one-import-block',
     scenario: 'import-targets-are-exactly-the-module-resources' do
    targets = import_blocks.map(&:first)

    expect(targets.tally.select do |_to, count|
      count > 1
    end.keys).to eq([]), 'some addresses have more than one import block'
    expect(targets).to match_array(ADDRESSES)
  end

  it 'resolves every import id from the tfvars to the live id in the inventory',
     requirement: 'every-live-resource-is-adopted-by-exactly-one-import-block',
     scenario: 'every-inventory-resource-has-one-import-block-with-its-live-id' do
    blocks = import_blocks

    %w[stage prod].each do |environment|
      values = tfvars(environment)
      resolved = blocks.to_h { |to, id| [to, resolve(id.to_s, values)] }
      expected = expected_ids(environment)

      expect(expected.keys).to match_array(ADDRESSES)
      expect(resolved).to eq(expected), "#{environment}: import ids differ from the inventory"
    end
  end

  it 'passes only for the named unmanaged entries and names any other uncovered entry',
     requirement: 'every-live-resource-is-adopted-by-exactly-one-import-block',
     scenario: 'unmanaged-inventory-entries-are-named' do
    targets = import_blocks.map(&:first)

    UNMANAGED.each_value { |reason| expect(reason.strip).not_to be_empty }
    %w[stage prod].each do |environment|
      unclassified = inventory_entries(environment).reject do |entry|
        META.include?(entry) || UNMANAGED.key?(entry) || COVERED.key?(entry)
      end
      expect(unclassified).to eq([]),
"#{environment}: inventory entries with no import block and no reason: #{unclassified}"
    end
    missing = COVERED.values.uniq - targets
    expect(missing).to eq([]), "covered inventory entries whose address has no import block: #{missing}"
  end
end
