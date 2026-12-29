# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/policy_plan'

# Red tests for the plan-policies change (capability: plan-policies), tasks.md
# 1.2. Each example builds a plan JSON by hand, runs
# `conftest test --policy policy/plan --output json` on it and reads the exit
# code and the failure messages. `terraform: true`: the examples run only with
# GREETER_TERRAFORM_TESTS=1 and conftest on PATH, as the "Terraform" CI job has.
RSpec.describe 'Plan policies in policy/plan', :terraform do
  let(:repo_root) { PolicyPlan::REPO_ROOT }

  def pplan = PolicyPlan

  def run(*changes) = pplan.evaluate(pplan.plan(*changes))

  def message(rule, address) = "#{rule}: #{address}"

  # The exit code first, so a run that could not load the policies fails here
  # with conftest's own words.
  def expect_run(result, exit_code, messages, label = 'run')
    expect(result.exit).to eq(exit_code), "#{label}: exit #{result.exit}, #{result.stderr.strip}"
    expect(result.messages).to eq(messages.sort), "#{label}: messages #{result.messages}"
  end

  # A role policy attachment of the ARN, at an address that holds a name.
  def attach(arn, name, **)
    address = "module.t.aws_iam_role_policy_attachment.#{name}"
    pplan.attachment('aws_iam_role_policy_attachment', arn, address: address, **)
  end

  def carrier_address(kind, index) = "module.t.#{kind}.case_#{index}"

  # Runs one plan per carrier. Each case is [name, policy document, outcome];
  # a :deny case must give one message `id: <its address>`.
  def expect_cases_on_every_carrier(cases, rule)
    pplan::CARRIERS.each do |kind|
      changes = cases.each_with_index.map { |(_, policy, _), i| pplan.carrier(kind, carrier_address(kind, i), policy) }
      expected = cases.each_with_index.filter_map do |(_, _, outcome), i|
        message(rule, carrier_address(kind, i)) if outcome == :deny
      end
      expect_run(run(*changes), expected.empty? ? 0 : 1, expected, "carrier #{kind}: #{cases.map(&:first)}")
    end
  end

  def allowed_xray = %w[xray:PutTraceSegments xray:PutSpans xray:PutSpansForIndexing]

  def put_metric_data = 'cloudwatch:PutMetricData'

  def namespace_condition(value) = { 'StringEquals' => { 'cloudwatch:namespace' => value } }

  def conditioned(action, resource, condition) = pplan.allow(action, resource).merge('Condition' => condition)

  # Conditions that do not limit PutMetricData to a namespace (design.md D3).
  def denied_conditions
    [
      ['an empty string', namespace_condition('')],
      ['an empty list', namespace_condition([])],
      ['a list with an empty member', namespace_condition(['Custom/App', ''])],
      ['a list with a member that is a number', namespace_condition(['Custom/App', 5])],
      ['a number', namespace_condition(5)],
      ['null', namespace_condition(nil)],
      ['StringLike', { 'StringLike' => { 'cloudwatch:namespace' => 'CloudWatchSynthetics' } }],
      ['StringEqualsIgnoreCase', { 'StringEqualsIgnoreCase' => { 'cloudwatch:namespace' => 'CloudWatchSynthetics' } }],
      ['another key', { 'StringEquals' => { 'aws:RequestedRegion' => 'CloudWatchSynthetics' } }],
      ['a StringEquals that is a string', { 'StringEquals' => 'CloudWatchSynthetics' }],
      ['an empty object', {}],
      ['a Condition that is a string', 'CloudWatchSynthetics'],
      ['a Condition that is a list', ['CloudWatchSynthetics']],
      ['a Condition that is null', nil]
    ]
  end

  # Each case is [label, policy document, :deny] for expect_cases_on_every_carrier.
  def denied_put_metric_data_cases(condition)
    bare = pplan.allow(put_metric_data, '*')
    cases = [['no Condition', [bare]],
             ['the action in upper case, no Condition', [pplan.allow('CLOUDWATCH:putmetricdata', '*')]],
             ['the action in a list with ListAllMyBuckets, no Condition',
              [pplan.allow(['s3:ListAllMyBuckets', put_metric_data], '*')]],
             ['two statements, one without the Condition', [conditioned(put_metric_data, '*', condition), bare]],
             ['cloudwatch:* with the Condition', [conditioned('cloudwatch:*', '*', condition)]]]
    cases.map { |label, statements| [label, pplan.document(statements), :deny] } + denied_condition_cases
  end

  # PutMetricData on Resource arn:* without a valid namespace condition.
  def denied_broad_put_metric_data_cases
    statements = [['no Condition', pplan.allow(put_metric_data, 'arn:*')]] +
                 denied_conditions.map { |label, bad| [label, conditioned(put_metric_data, 'arn:*', bad)] }
    statements.map { |label, statement| [label, pplan.document([statement]), :deny] }
  end

  def denied_condition_cases
    denied_conditions.map do |label, condition|
      [label, pplan.document([conditioned(put_metric_data, '*', condition)]), :deny]
    end
  end

  # --- plan-policies: the ten rules -------------------------------------------

  it 'gives every policy a unit test file, names ten rule ids and verifies',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'every-policy-has-a-unit-test-file' do
    sources = Dir[File.join(pplan::POLICY_DIR, '**', '*.rego')].grep_v(/_test\.rego\z/)
    expect(sources).not_to be_empty, 'policy/plan holds no policy file'
    sources.each do |source|
      test_file = source.sub(/\.rego\z/, '_test.rego')
      shown = test_file.delete_prefix("#{repo_root}/")
      expect(File.exist?(test_file)).to be(true), "#{shown} is missing"
      expect(File.read(test_file)).to match(/^test_\w+\s+(?:if|\{)/), "#{shown} holds no test_ rule"
    end

    ids = pplan.evaluate(pplan.every_rule_broken).messages.map { |text| text.split(': ', 2).first }.uniq
    expect(ids).to match_array(pplan::RULE_IDS)
    verified = pplan.verify
    expect(verified.exit).to eq(0), verified.output
  end

  it 'passes a table with all three protections, with or without a kms_key_arn',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'a-table-with-all-three-protections-passes' do
    [nil, '', pplan::KEY_ARN].each do |arn|
      encryption = { 'enabled' => true }
      encryption['kms_key_arn'] = arn unless arn.nil?
      after = pplan.protected_table.merge('server_side_encryption' => [encryption])
      expect_run(run(pplan.table(after)), 0, [], "kms_key_arn #{arn.inspect}")
    end
  end

  it 'denies a table that lacks one protection, and names all three when it lacks all',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'a-table-that-lacks-a-protection-is-denied' do
    base = pplan.protected_table
    cases = [
      [base.merge('deletion_protection_enabled' => false), 'dynamodb-deletion-protection'],
      [base.merge('deletion_protection_enabled' => nil), 'dynamodb-deletion-protection'],
      [base.except('point_in_time_recovery'), 'dynamodb-point-in-time-recovery'],
      [base.merge('point_in_time_recovery' => []), 'dynamodb-point-in-time-recovery'],
      [base.merge('point_in_time_recovery' => [{ 'enabled' => false }]), 'dynamodb-point-in-time-recovery'],
      [base.except('server_side_encryption'), 'dynamodb-sse-enabled'],
      [base.merge('server_side_encryption' => []), 'dynamodb-sse-enabled'],
      [base.merge('server_side_encryption' => [{ 'enabled' => false }]), 'dynamodb-sse-enabled']
    ]
    cases.each_with_index do |(after, id), index|
      expect_run(run(pplan.table(after)), 1, [message(id, pplan::TABLE)], "case #{index} (#{id})")
    end

    all = { 'deletion_protection_enabled' => false, 'point_in_time_recovery' => [], 'server_side_encryption' => [] }
    expected = %w[dynamodb-deletion-protection dynamodb-point-in-time-recovery dynamodb-sse-enabled]
    expect_run(run(pplan.table(all)), 1, expected.map { |id| message(id, pplan::TABLE) }, 'all three broken')
  end

  it 'denies a key without rotation and passes one with it',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'a-key-without-rotation-is-denied' do
    [false, nil].each do |value|
      expect_run(run(pplan.key({ 'enable_key_rotation' => value })), 1, [message('kms-key-rotation', pplan::KEY)],
                 "rotation #{value.inspect}")
    end
    expect_run(run(pplan.key({ 'enable_key_rotation' => true })), 0, [], 'rotation true')
  end

  it 'needs a positive retention and a key on a log group',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'a-log-group-needs-a-positive-retention-and-a-key' do
    [nil, 0, -1].each do |days|
      after = pplan.good_log_group.merge('retention_in_days' => days)
      expect_run(run(pplan.log_group(after)), 1, [message('log-group-retention', pplan::LOG_GROUP)],
"retention #{days.inspect}")
    end
    [nil, ''].each do |key|
      after = pplan.good_log_group.merge('kms_key_id' => key)
      expect_run(run(pplan.log_group(after)), 1, [message('log-group-kms-key', pplan::LOG_GROUP)],
"kms_key_id #{key.inspect}")
    end
    expect_run(run(pplan.log_group), 0, [], 'retention 14 with a key')
  end

  it 'allows Resource star only for allowlisted actions, on all five carriers',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'resource-star-is-allowed-only-for-allowlisted-actions' do
    one_object = JSON.generate('Version' => '2012-10-17', 'Statement' => pplan.allow('s3:GetObject', '*'))
    odd_effect = lambda { |effect|
      pplan.document([{ 'Effect' => effect, 'Action' => 's3:GetObject', 'Resource' => '*' }.compact])
    }
    cases = [
      ['an action off the list', pplan.document([pplan.allow('s3:GetObject', '*')]), :deny],
      ['the action star', pplan.document([pplan.allow('*', '*')]), :deny],
      ['one action off the list in a list', pplan.document([pplan.allow(['xray:PutSpans', 's3:GetObject'], '*')]),
       :deny],
      ['star inside a resource list', pplan.document([pplan.allow('s3:GetObject', ['arn:aws:s3:::example', '*'])]),
       :deny],
      ['a statement that is one object', one_object, :deny],
      ['Effect allow in lower case', odd_effect.call('allow'), :deny],
      ['Effect Alow', odd_effect.call('Alow'), :deny],
      ['no Effect', odd_effect.call(nil), :deny],
      ['the three X-Ray actions', pplan.document([pplan.allow(allowed_xray, '*')]), :pass],
      ['an action in other letter case', pplan.document([pplan.allow('XRAY:putspans', '*')]), :pass],
      ['a Deny statement', pplan.document([{ 'Effect' => 'Deny', 'Action' => 's3:GetObject', 'Resource' => '*' }]),
       :pass],
      ['an Allow on a specific ARN', pplan.document([pplan.allow('s3:*', 'arn:aws:s3:::example')]), :pass]
    ]
    expect_cases_on_every_carrier(cases, 'iam-wildcard-resource')
  end

  it 'holds four allowlisted actions, and PutMetricData only under a namespace condition',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'the-allowlist-holds-exactly-five-actions' do
    listed = %w[xray:PutTraceSegments xray:PutSpans xray:PutSpansForIndexing s3:ListAllMyBuckets]
    unlisted = %w[xray:PutTelemetryRecords s3:ListBucket cloudwatch:PutMetricAlarm logs:* kms:*]
    cases = listed.map { |action| [pplan.allow(action, '*'), :pass] } +
            [[conditioned(put_metric_data, '*', namespace_condition('CloudWatchSynthetics')), :pass],
             [pplan.allow(put_metric_data, '*'), :deny]] +
            unlisted.map { |action| [pplan.allow(action, '*'), :deny] }
    changes = cases.each_with_index.map do |(statement, _), i|
      pplan.carrier(:role_policy, carrier_address(:role_policy, i), pplan.document([statement]))
    end
    expected = cases.each_with_index.filter_map do |(_, outcome), i|
      message('iam-wildcard-resource', carrier_address(:role_policy, i)) if outcome == :deny
    end
    expect_run(run(*changes), 1, expected, 'four actions, PutMetricData with and without the condition, five others')
  end

  it 'allows PutMetricData on Resource star only under a StringEquals condition on cloudwatch:namespace',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'putmetricdata-on-resource-star-needs-a-namespace-condition' do
    ok = namespace_condition('CloudWatchSynthetics')
    passing = [
      ['a string', conditioned(put_metric_data, '*', ok)],
      ['another string', conditioned(put_metric_data, '*', namespace_condition('Custom/App'))],
      ['a list', conditioned(put_metric_data, '*', namespace_condition(%w[CloudWatchSynthetics Custom/App]))],
      ['an extra key',
       conditioned(put_metric_data, '*',
                   'StringEquals' => { 'cloudwatch:namespace' => 'CloudWatchSynthetics',
                                       'aws:RequestedRegion' => 'eu-west-2' })],
      ['an extra operator',
       conditioned(put_metric_data, '*', ok.merge('StringLike' => { 'aws:UserAgent' => 'example*' }))],
      ['the action in upper case', conditioned('CLOUDWATCH:putmetricdata', '*', ok)],
      ['the action in a list with ListAllMyBuckets',
       conditioned(['s3:ListAllMyBuckets', put_metric_data], '*', ok)]
    ].map { |label, statement| [label, pplan.document([statement]), :pass] }
    expect_cases_on_every_carrier(passing + denied_put_metric_data_cases(ok), 'iam-wildcard-resource')
  end

  it 'denies NotAction and NotResource in an Allow on all five carriers',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'notaction-and-notresource-in-an-allow-are-denied' do
    not_action = { 'Effect' => 'Allow', 'NotAction' => 'iam:*', 'Resource' => 'arn:aws:s3:::example' }
    not_resource = { 'Effect' => 'Allow', 'Action' => 's3:GetObject', 'NotResource' => 'arn:aws:s3:::secret' }
    cases = [
      ['an Allow with NotAction', pplan.document([not_action]), :deny],
      ['an Allow with NotResource', pplan.document([not_resource]), :deny],
      ['a Deny with NotAction', pplan.document([not_action.merge('Effect' => 'Deny')]), :pass],
      ['two statements break the rule', pplan.document([not_action, not_resource]), :deny]
    ]
    expect_cases_on_every_carrier(cases, 'iam-not-action-or-resource')
  end

  it 'does not check trust policies, key policies or a harmless attachment',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'trust-policies-and-other-policies-are-not-checked' do
    trust = pplan.document([{ 'Effect' => 'Allow', 'Principal' => '*', 'NotAction' => 'iam:*', 'Resource' => '*' }])
    role = pplan.change('module.t.aws_iam_role.trust', 'aws_iam_role',
                     { 'name' => 'r', 'assume_role_policy' => trust, 'inline_policy' => [] })
    key = pplan.key({ 'enable_key_rotation' => true, 'policy' => pplan.document([pplan.allow('kms:*', '*')]) })
    lambda_policy = 'arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole'
    attached = pplan.attachment('aws_iam_role_policy_attachment', lambda_policy,
address: 'module.t.aws_iam_role_policy_attachment.basic')
    expect_run(run(role, key, attached), 0, [])
  end

  it 'skips a deleted resource and checks every other action',
     requirement: 'plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings',
     scenario: 'a-deleted-resource-is-not-checked-and-every-other-action-is' do
    broken = pplan.good_log_group.merge('retention_in_days' => 0)
    actions = [%w[delete], %w[no-op], %w[create], %w[update], %w[delete create]]
    changes = actions.each_with_index.map do |list, i|
      pplan.log_group(broken, address: "module.api.aws_cloudwatch_log_group.case_#{i}", actions: list)
    end
    expected = actions.each_with_index.filter_map do |list, i|
      message('log-group-retention', "module.api.aws_cloudwatch_log_group.case_#{i}") unless list == %w[delete]
    end
    expect_run(run(*changes), 1, expected, 'five actions')
    expect_run(run(changes.first), 0, [], 'a delete alone')
  end

  # --- plan-policies: iam-broad-resource --------------------------------------

  def broad_resources
    %w[
      ** ? arn:* arn:aws:*
      arn:aws:*:eu-west-2:111111111111:table/example arn:aws:dyna*:eu-west-2:111111111111:table/example
      arn:aws:s3:::* arn:aws:s3:::*/x
      arn:aws:sns:eu-west-2:111111111111:* arn:aws:sqs:eu-west-2:111111111111:*
      arn:aws:execute-api:eu-west-2:111111111111:* arn:aws:dynamodb:eu-west-2:111111111111:table/*
      arn:aws:lambda:eu-west-2:111111111111:function* arn:aws:logs:eu-west-2:111111111111:log-group:*
      arn:aws:logs:eu-west-2:111111111111:log-group:/* arn:aws:kms:eu-west-2:111111111111:key/*
      arn:aws:iam::111111111111:role/* arn:aws:apigateway:eu-west-2::/apis/*
    ]
  end

  def named_resources
    %w[
      * arn:aws:s3:::example-bucket arn:aws:s3:::example-bucket/* arn:aws:s3:::greeter-*
      arn:aws:logs:eu-west-2:111111111111:log-group:/aws/lambda/cwsyn-*
      arn:aws:dynamodb:eu-west-2:111111111111:table/example
      arn:aws:dynamodb:eu-west-2:111111111111:table/example/index/*
      arn:aws:apigateway:eu-west-2::/apis/abc123/* arn:aws:sns:eu-west-2:111111111111:topic:*
      arn:aws:kms:eu-west-2:111111111111:key/example
    ]
  end

  # The statements of the function policy (unchanged since v0.1.0) and the
  # canary policy of greeter-infra-modules at
  # 6377b585b18405b632073899bdedde424a66c958 (v0.2.0), as
  # modules/observability/main.tf writes them.
  def function_statements
    [pplan.allow(%w[dynamodb:GetItem dynamodb:PutItem dynamodb:UpdateItem],
                 'arn:aws:dynamodb:eu-west-2:111111111111:table/example'),
     pplan.allow('kms:Decrypt', pplan::KEY_ARN),
     pplan.allow(allowed_xray, '*')]
  end

  def canary_statements
    [pplan.allow(%w[s3:PutObject s3:GetObject s3:GetBucketLocation],
                 %w[arn:aws:s3:::example-bucket arn:aws:s3:::example-bucket/*]),
     pplan.allow(%w[s3:ListAllMyBuckets], '*'),
     conditioned([put_metric_data], '*', namespace_condition('CloudWatchSynthetics')),
     pplan.allow(%w[logs:CreateLogGroup logs:CreateLogStream logs:PutLogEvents],
                 'arn:aws:logs:eu-west-2:111111111111:log-group:/aws/lambda/cwsyn-*'),
     pplan.allow(%w[kms:GenerateDataKey kms:Decrypt], pplan::KEY_ARN)]
  end

  def broad_message(address) = message('iam-broad-resource', address)

  it 'denies a broad Resource for an action off the allowlist, on all five carriers',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist' do
    single = broad_resources.map do |resource|
      [resource, pplan.document([pplan.allow('s3:GetObject', resource)]), :deny]
    end
    listed = broad_resources.map do |resource|
      resources = [resource, 'arn:aws:s3:::example-bucket']
      ["#{resource} in a list", pplan.document([pplan.allow('s3:GetObject', resources)]), :deny]
    end
    with_list = broad_resources.map do |resource|
      ["#{resource} with an action list", pplan.document([pplan.allow(%w[xray:PutSpans s3:GetObject], resource)]),
       :deny]
    end
    expect_cases_on_every_carrier(single + listed + with_list, 'iam-broad-resource')
  end

  it 'counts a statement as an Allow for a broad Resource unless its Effect is exactly Deny',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'a-statement-counts-as-an-allow-unless-its-effect-is-exactly-deny' do
    odd_effect = lambda { |effect|
      pplan.document([{ 'Effect' => effect, 'Action' => 's3:GetObject', 'Resource' => 'arn:aws:s3:::*' }.compact])
    }
    one_object = JSON.generate('Version' => '2012-10-17', 'Statement' => pplan.allow('s3:GetObject', 'arn:aws:s3:::*'))
    cases = [
      ['Effect allow in lower case', odd_effect.call('allow'), :deny],
      ['Effect Alow', odd_effect.call('Alow'), :deny],
      ['no Effect', odd_effect.call(nil), :deny],
      ['a Deny statement', odd_effect.call('Deny'), :pass],
      ['a statement that is one object', one_object, :deny]
    ]
    expect_cases_on_every_carrier(cases, 'iam-broad-resource')
  end

  it 'passes a named Resource, and leaves Resource star to iam-wildcard-resource',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'a-named-resource-passes' do
    changes = named_resources.each_with_index.map do |resource, i|
      pplan.carrier(:role_policy, carrier_address(:role_policy, i),
                    pplan.document([pplan.allow('s3:GetObject', resource)]))
    end
    result = run(*changes)

    expect(result.messages.grep(/\Aiam-broad-resource:/)).to eq([]), "a named Resource was denied: #{result.messages}"
    expect_run(result, 1, [message('iam-wildcard-resource', carrier_address(:role_policy, 0))], 'Resource star')
  end

  it 'passes a wildcard only in the partition, region or account of a named resource',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'a-wildcard-only-in-the-partition-region-or-account-of-a-named-resource-passes' do
    resources = %w[arn:aws:dynamodb:*:*:table/example arn:aws:dynamodb:eu-west-2:*:table/example
                   arn:*:s3:::example-bucket]
    changes = resources.each_with_index.map do |resource, i|
      pplan.carrier(:role_policy, carrier_address(:role_policy, i),
                    pplan.document([pplan.allow('s3:GetObject', resource)]))
    end
    expect_run(run(*changes), 0, [])
  end

  it 'denies a broad Resource only for an action off the allowlist',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'only-an-action-off-the-allowlist-makes-a-broad-resource-a-denial' do
    listed = %w[xray:PutTraceSegments xray:PutSpans xray:PutSpansForIndexing s3:ListAllMyBuckets]
    ok = namespace_condition('CloudWatchSynthetics')
    quiet = {
      'xray:PutSpans' => pplan.document([pplan.allow('xray:PutSpans', 'arn:*')]),
      'the four allowlisted actions' => pplan.document([pplan.allow(listed, 'arn:*')]),
      'PutMetricData with the namespace condition' => pplan.document([conditioned(put_metric_data, 'arn:*', ok)]),
      'NotAction and no Action' => pplan.document([{ 'Effect' => 'Allow', 'NotAction' => 'iam:*',
                                                     'Resource' => 'arn:*' }]),
      'an Action that is a number' => pplan.document([pplan.allow(5, 'arn:*')])
    }
    quiet.each do |label, policy|
      result = run(pplan.carrier(:role_policy, carrier_address(:role_policy, 0), policy))
      expect(result.messages.grep(/\Aiam-broad-resource:/)).to eq([]), "#{label}: #{result.messages}"
    end

    expect_cases_on_every_carrier(denied_broad_put_metric_data_cases, 'iam-broad-resource')

    both = pplan.document([pplan.allow('s3:GetObject', %w[* arn:*])])
    address = carrier_address(:role_policy, 0)
    expect_run(run(pplan.carrier(:role_policy, address, both)), 1,
               [message('iam-wildcard-resource', address), broad_message(address)], 'star and arn:*')
  end

  it 'gives one message for one resource, whatever the number of broad statements and ARNs',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'one-resource-gives-one-message' do
    policy = pplan.document([pplan.allow('s3:GetObject', 'arn:*'), pplan.allow('kms:Decrypt', 'arn:aws:s3:::*'),
                             pplan.allow('s3:GetObject', ['arn:*', '**', 'arn:aws:s3:::*'])])
    address = carrier_address(:role_policy, 0)
    result = run(pplan.carrier(:role_policy, address, policy))

    expect_run(result, 1, [broad_message(address)])
    expect(result.messages.join).not_to match(/arn:|s3:|kms:/), 'the message holds a Resource or an Action'
  end

  it 'passes the function policy and the canary policy of the pinned modules',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'the-policies-of-the-pinned-modules-pass' do
    changes = [
      pplan.carrier(:role_policy, 'module.api.aws_iam_role_policy.function', pplan.document(function_statements)),
      pplan.carrier(:role_policy, 'module.observability.aws_iam_role_policy.canary', pplan.document(canary_statements))
    ]
    expect_run(run(*changes), 0, [])
  end

  it 'judges only a known identity policy document, with no error for a value of the wrong type',
     requirement: 'a-broad-resource-is-denied-for-an-action-off-the-allowlist',
     scenario: 'only-a-known-document-is-judged' do
    broad = pplan.document([pplan.allow('s3:GetObject', 'arn:aws:s3:::*')])
    role = pplan.change('module.t.aws_iam_role.trust', 'aws_iam_role',
                        { 'name' => 'r', 'assume_role_policy' => broad, 'inline_policy' => [] })
    key = pplan.key({ 'enable_key_rotation' => true, 'policy' => broad })
    carry = lambda { |i, policy, **options|
      pplan.carrier(:role_policy, carrier_address(:role_policy, i), policy, **options)
    }
    changes = [
      carry.call(0, nil, unknown: true, actions: ['create']), carry.call(1, '{"Resource": "arn:*"'),
      carry.call(2, pplan.document([pplan.allow('s3:GetObject', 5)])),
      carry.call(3, pplan.document([pplan.allow('s3:GetObject', [nil, 5])])),
      role, key, carry.call(4, broad, actions: ['delete'])
    ]
    result = run(*changes)

    expect_run(result, 0, [])
    expect(result.stderr.strip).to eq(''), "conftest reported an error: #{result.stderr.strip}"
  end

  # --- plan-policies: admin managed policies ----------------------------------

  it 'denies each admin managed policy on each attachment type',
     requirement: 'aws-managed-admin-policies-are-not-attached-to-a-role-user-or-group',
     scenario: 'each-admin-managed-policy-is-denied-on-each-attachment-type' do
    pplan::ATTACHMENT_TYPES.product(pplan::ADMIN_ARNS).each do |type, arn|
      address = "module.api.#{type}.managed[\"#{arn}\"]"
      result = run(pplan.attachment(type, arn, address: address))
      expect_run(result, 1, [message('iam-admin-managed-policy', address)], "#{type} #{arn}")
    end
  end

  it 'passes any other managed policy, because the whole ARN must match',
     requirement: 'aws-managed-admin-policies-are-not-attached-to-a-role-user-or-group',
     scenario: 'any-other-managed-policy-passes' do
    arns = %w[
      arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
      arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess
      arn:aws:iam::aws:policy/ReadOnlyAccess
      arn:aws:iam::aws:policy/AdministratorAccess-Amplify
      arn:aws:iam::111111111111:policy/AdministratorAccess
    ] << nil
    changes = arns.each_with_index.map { |arn, i| attach(arn, "case_#{i}") }
    expect_run(run(*changes), 0, [])
  end

  it 'passes an unknown policy_arn, skips a delete and checks every other action',
     requirement: 'aws-managed-admin-policies-are-not-attached-to-a-role-user-or-group',
     scenario: 'an-unknown-policy-arn-passes-and-a-delete-is-not-checked' do
    admin = pplan::ADMIN_ARNS.first
    address = 'module.t.aws_iam_role_policy_attachment.admin'
    unknown = attach(nil, 'admin', unknown: { 'policy_arn' => true }, actions: ['create'])
    expect_run(run(unknown), 0, [], 'an unknown policy_arn')
    expect_run(run(attach(admin, 'admin', actions: ['delete'])), 0, [], 'a delete')
    [%w[no-op], %w[create], %w[update], %w[delete create]].each do |actions|
      result = run(attach(admin, 'admin', actions: actions))
      expect_run(result, 1, [message('iam-admin-managed-policy', address)], actions.join(','))
    end
  end

  # --- plan-policies: known values and messages -------------------------------

  it 'passes every unknown value',
     requirement: 'a-rule-denies-only-a-known-value-and-names-no-value',
     scenario: 'an-unknown-value-passes' do
    base = pplan.protected_table
    table = lambda do |name, after, unknown|
      pplan.table(after, address: "module.t.aws_dynamodb_table.#{name}", unknown: unknown, actions: ['create'])
    end
    no_protection = base.merge('deletion_protection_enabled' => nil)
    unknown_group = { 'retention_in_days' => true, 'kms_key_id' => true }
    changes = [
      table.call('protection', no_protection, { 'deletion_protection_enabled' => true }),
      table.call('recovery_block', base.merge('point_in_time_recovery' => []), { 'point_in_time_recovery' => true }),
      table.call('recovery_enabled', base.merge('point_in_time_recovery' => [{ 'enabled' => nil }]),
                 { 'point_in_time_recovery' => [{ 'enabled' => true }] }),
      table.call('encryption_block', base.merge('server_side_encryption' => []), { 'server_side_encryption' => true }),
      table.call('encryption_enabled', base.merge('server_side_encryption' => [{ 'enabled' => nil }]),
                 { 'server_side_encryption' => [{ 'enabled' => true }] }),
      pplan.key({ 'enable_key_rotation' => nil }, unknown: { 'enable_key_rotation' => true }, actions: ['create']),
      pplan.log_group({ 'retention_in_days' => nil, 'kms_key_id' => nil }, unknown: unknown_group,
                                                                           actions: ['create']),
      pplan.carrier(:role_policy, 'module.t.aws_iam_role_policy.unknown', nil, unknown: true, actions: ['create']),
      attach(nil, 'unknown', unknown: { 'policy_arn' => true }, actions: ['create'])
    ]
    expect_run(run(*changes), 0, [])
  end

  it 'denies a known bad value next to an unknown one',
     requirement: 'a-rule-denies-only-a-known-value-and-names-no-value',
     scenario: 'a-known-bad-value-is-denied-next-to-an-unknown-one' do
    broken_table = pplan.protected_table.merge('deletion_protection_enabled' => false, 'point_in_time_recovery' => [])
    table = pplan.table(broken_table, unknown: { 'point_in_time_recovery' => true })
    group = pplan.log_group({ 'retention_in_days' => 0, 'kms_key_id' => nil }, unknown: { 'kms_key_id' => true })
    expected = [message('dynamodb-deletion-protection', pplan::TABLE), message('log-group-retention', pplan::LOG_GROUP)]
    expect_run(run(table, group), 1, expected)
  end

  it 'prints only the rule id and the address, with odd characters replaced by a question mark',
     requirement: 'a-rule-denies-only-a-known-value-and-names-no-value',
     scenario: 'a-message-holds-the-rule-id-and-the-address-only' do
    keyed = 'module.api.aws_cloudwatch_log_group.this["a b"]'
    odd = "module.api.aws_cloudwatch_log_group.this[\"a\nb\e\u00e9\"]"
    odd_printed = 'module.api.aws_cloudwatch_log_group.this["a?b??"]'
    marked_group = pplan.good_log_group.merge('retention_in_days' => 0, 'tags' => { 'Name' => 'MARKER_TAG' })
    policy = pplan.document([pplan.allow('s3:GetObject', '*').merge('Sid' => 'MARKER_SID'),
                             pplan.allow('s3:GetObject', 'arn:*MARKER_BROAD'),
                             { 'Effect' => 'Allow', 'NotAction' => 'iam:*', 'Resource' => 'arn:aws:s3:::MARKER_ARN' }])
    broken_table = { 'deletion_protection_enabled' => false, 'point_in_time_recovery' => [],
                     'server_side_encryption' => [] }
    changes = [
      pplan.log_group(marked_group, address: keyed), pplan.log_group(marked_group, address: odd),
      pplan.table(broken_table), pplan.key({ 'enable_key_rotation' => false }),
      pplan.carrier(:role_policy, 'module.api.aws_iam_role_policy.broken', policy),
      attach(pplan::ADMIN_ARNS.first, 'admin')
    ]
    broken_policy = 'module.api.aws_iam_role_policy.broken'
    table_ids = %w[dynamodb-deletion-protection dynamodb-point-in-time-recovery dynamodb-sse-enabled]
    expected = [message('log-group-retention', keyed), message('log-group-retention', odd_printed),
                message('kms-key-rotation', pplan::KEY), message('iam-wildcard-resource', broken_policy),
                message('iam-broad-resource', broken_policy),
                message('iam-not-action-or-resource', broken_policy),
                message('iam-admin-managed-policy', 'module.t.aws_iam_role_policy_attachment.admin')] +
               table_ids.map { |rule| message(rule, pplan::TABLE) }
    result = run(*changes)

    expect_run(result, 1, expected)
    expect(result.messages).to all(match(/\A[a-z][a-z0-9-]*: [ -~]+\z/))
    expect(result.output).not_to include('MARKER_')
  end
end
