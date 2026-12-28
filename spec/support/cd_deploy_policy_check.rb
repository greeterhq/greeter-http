# frozen_string_literal: true

require 'json'

# Expectations for the CD Terraform deploy policies of adopt-shared-roles
# (design.md D4), derived from each environment's inventory. Each check
# returns an Array of messages naming the file and what is wrong (empty when
# the policy is right).
module CdDeployPolicyCheck # rubocop:disable Metrics/ModuleLength
  ROOT = File.expand_path('../..', __dir__)
  ENVIRONMENTS = %w[prod stage].freeze
  ACCOUNT = '757721680185'
  REGION = 'eu-west-2'
  STATE_BUCKET = 'greeterhq-tfstate-757721680185-eu-west-2'
  STATE_BUCKET_ARN = "arn:aws:s3:::#{STATE_BUCKET}".freeze
  T4_ACTIONS = %w[logs:DescribeLogGroups].freeze
  VIA_LAMBDA = 'lambda.eu-west-2.amazonaws.com'
  # The one statement besides T4 that may name an ARN outside the environment
  # (read-composite-alarms design.md D1): CloudTrail records the composite
  # alarms' DescribeAlarms denial on alarm:*, so no named ARN can allow it.
  DESCRIBE_ALARMS = {
    'Sid' => 'CloudWatchDescribeAlarms',
    'Action' => %w[cloudwatch:DescribeAlarms],
    'Resource' => ["arn:aws:cloudwatch:#{REGION}:#{ACCOUNT}:alarm:*"]
  }.freeze

  # Read actions a Terraform refresh needs, per kind of resource (design.md D4).
  READS = {
    function: %w[lambda:GetFunction lambda:GetFunctionConfiguration lambda:GetFunctionCodeSigningConfig
                 lambda:GetPolicy lambda:ListVersionsByFunction lambda:ListTags
                 lambda:GetRuntimeManagementConfig lambda:GetFunctionRecursionConfig],
    layer: %w[lambda:GetLayerVersion],
    role: %w[iam:GetRole iam:GetRolePolicy iam:ListRolePolicies iam:ListAttachedRolePolicies],
    key: %w[kms:DescribeKey kms:GetKeyPolicy kms:GetKeyRotationStatus kms:ListResourceTags],
    table: %w[dynamodb:DescribeTable dynamodb:DescribeContinuousBackups dynamodb:DescribeTimeToLive
              dynamodb:ListTagsOfResource],
    log_group: %w[logs:ListTagsForResource],
    api: %w[apigateway:GET],
    topic: %w[sns:GetTopicAttributes sns:ListTagsForResource],
    # cloudwatch:DescribeAlarms is not here: it comes only from DESCRIBE_ALARMS.
    alarm: %w[cloudwatch:ListTagsForResource],
    dashboard: %w[cloudwatch:GetDashboard],
    # The bucket reads of aws_s3_bucket and the module's encryption, public
    # access block and lifecycle resources, each named (s3:ListBucket for the
    # existence check, GetBucket* and Get*Configuration).
    bucket: %w[s3:ListBucket s3:GetBucketPolicy s3:GetBucketAcl s3:GetBucketCORS s3:GetBucketWebsite
               s3:GetBucketVersioning
               s3:GetAccelerateConfiguration s3:GetBucketRequestPayment s3:GetBucketLogging
               s3:GetLifecycleConfiguration s3:GetReplicationConfiguration s3:GetEncryptionConfiguration
               s3:GetBucketObjectLockConfiguration s3:GetBucketTagging s3:GetBucketLocation
               s3:GetBucketPublicAccessBlock],
    canary: %w[synthetics:GetCanary synthetics:ListTagsForResource]
  }.freeze

  # tag-permissions design.md D1 to D4: the three tag statements, the tag
  # actions of TagOwnResources, the two tag keys and the conditions that every
  # tag statement carries.
  TAG_SIDS = %w[TagOwnResources TagApiPatch TagApi].freeze
  TAG_ACTIONS = %w[lambda:TagResource iam:TagRole kms:TagResource dynamodb:TagResource logs:TagResource
                   sns:TagResource cloudwatch:TagResource synthetics:TagResource s3:TagResource].freeze
  API_TAG_ACTIONS = { 'TagApiPatch' => 'apigateway:PATCH', 'TagApi' => 'apigateway:POST' }.freeze
  API_ACTIONS = %w[apigateway:GET apigateway:PATCH apigateway:POST].freeze
  TAG_WRITE_ACTIONS = (TAG_ACTIONS + API_TAG_ACTIONS.values).freeze
  TAG_KEYS = %w[Service Environment].freeze
  # ForAllValues is also true for a request with no tag keys, so Null is needed
  # for apigateway:PATCH not to allow changes to the API settings (D4).
  TAG_CONDITION = {
    'ForAllValues:StringEquals' => { 'aws:TagKeys' => TAG_KEYS },
    'Null' => { 'aws:TagKeys' => 'false' }
  }.freeze
  # The resource kinds whose ARN TagOwnResources names (the layer, the dashboard
  # and the API take no tag permission from it).
  TAGGED_KINDS = %i[function role key table log_group topic alarm bucket canary].freeze
  STAGE_SUFFIX = '/stages/$default'
  SIZE_LIMIT = 10_240

  # Write actions a policy may hold at all (design.md D4).
  WRITES = (%w[lambda:UpdateFunctionCode lambda:UpdateFunctionConfiguration iam:PassRole iam:PutRolePolicy
               s3:PutObject s3:DeleteObject kms:Encrypt kms:CreateGrant] + TAG_WRITE_ACTIONS).freeze
  FORBIDDEN_PREFIXES = %w[Create Delete Remove Detach Put Schedule Disable].freeze
  ALLOWED_FORBIDDEN = %w[s3:PutObject s3:DeleteObject kms:CreateGrant iam:PutRolePolicy].freeze

  # canary-role-policy-permission design.md D1, D2, D6: the one statement that
  # lets a CD role write its own canary role's inline policy, and the only IAM
  # writes any other statement may hold.
  CANARY_SID = 'PutCanaryRolePolicy'
  CANARY_ACTION = 'iam:PutRolePolicy'
  IAM_WRITES_BESIDES_CANARY = %w[iam:PassRole iam:TagRole].freeze

  module_function

  def file(environment) = "infra/terraform/shared/policies/cd-deploy-#{environment}.json"
  def other(environment) = (ENVIRONMENTS - [environment]).first

  def policy(environment)
    path = File.join(ROOT, file(environment))
    return nil unless File.exist?(path)

    JSON.parse(File.read(path))
  end

  def inventory(environment)
    JSON.parse(File.read(File.join(ROOT, 'infra', 'terraform', 'inventory', "greeter-http-#{environment}.json")))
  end

  def state_key(environment) = "greeter-http/#{environment}.tfstate"
  def state_object(environment) = "#{STATE_BUCKET_ARN}/#{state_key(environment)}"
  def lock_object(environment) = "#{state_object(environment)}.tflock"

  # Kind => ARNs of one environment's resources, from its inventory.
  def resources(environment) # rubocop:disable Metrics/AbcSize
    inv = inventory(environment)
    api = inv.fetch('api').fetch('ApiId')
    alarms = inv.fetch('alarms').values_at('MetricAlarms', 'CompositeAlarms').flatten.map { |a| a.fetch('AlarmArn') }
    {
      function: [inv.fetch('function').fetch('FunctionArn')],
      layer: inv.fetch('function').fetch('Layers').map { |layer| layer.fetch('Arn') },
      role: [inv.fetch('function').fetch('Role'), inv.fetch('canary').fetch('ExecutionRoleArn')],
      key: [inv.fetch('kms_key').fetch('Arn')],
      table: [inv.fetch('table').fetch('TableArn')],
      log_group: inv.fetch('log_groups').values.map { |group| group.fetch('group').fetch('logGroupArn') },
      api: ["arn:aws:apigateway:#{REGION}::/apis/#{api}", "arn:aws:apigateway:#{REGION}::/apis/#{api}/*"],
      topic: [inv.fetch('topic').fetch('TopicArn')],
      alarm: alarms,
      dashboard: ["arn:aws:cloudwatch::#{ACCOUNT}:dashboard/greeter-http-#{environment}-slo"],
      bucket: ["arn:aws:s3:::#{inv.fetch('bucket').fetch('name')}"],
      canary: ["arn:aws:synthetics:#{REGION}:#{ACCOUNT}:canary:#{inv.fetch('canary').fetch('Name')}"]
    }
  end

  # Every ARN a statement of this environment's policy may name: its resources,
  # its state, and the API's $default stage and the two /tags/ ARNs that the tag
  # statements name (resources itself is unchanged: the drift check uses it).
  def allowed_resources(environment)
    resources(environment).values.flatten +
      [STATE_BUCKET_ARN, state_object(environment), lock_object(environment)] +
      api_tag_arns(environment) + api_tag_arns(environment).map { |arn| tags_arn(arn) }
  end

  def api_arn(environment) = resources(environment).fetch(:api).first
  def stage_arn(environment) = "#{api_arn(environment)}#{STAGE_SUFFIX}"
  def api_tag_arns(environment) = [api_arn(environment), stage_arn(environment)]
  def tags_arn(arn) = "arn:aws:apigateway:#{REGION}::/tags/#{arn}"
  def tag_resources(environment) = resources(environment).values_at(*TAGGED_KINDS).flatten

  def statements(policy) = Array(policy['Statement'])
  def actions(statement) = Array(statement['Action'])
  def resources_of(statement) = Array(statement['Resource'])

  def allows?(policy, action, resource)
    statements(policy).any? do |statement|
      statement['Effect'] == 'Allow' && actions(statement).include?(action) &&
        resources_of(statement).include?(resource)
    end
  end

  def missing(environment)
    ["#{file(environment)} is missing"]
  end

  # Every root resource can be read, and no statement but T4 names an ARN
  # outside this environment's resources and state.
  def reads(environment)
    policy = policy(environment) or return missing(environment)
    missing_reads(environment, policy) + describe_alarms(environment, policy) +
      foreign_names(environment, policy) + other_environment(environment, policy)
  end

  def describe_alarms_statement?(statement)
    statement['Sid'] == DESCRIBE_ALARMS['Sid'] && statement['Effect'] == 'Allow' &&
      actions(statement) == DESCRIBE_ALARMS['Action'] && resources_of(statement) == DESCRIBE_ALARMS['Resource'] &&
      (statement.keys - %w[Sid Effect Action Resource]).empty?
  end

  # Exactly one CloudWatchDescribeAlarms statement, exactly as DESCRIBE_ALARMS,
  # and no other statement that names cloudwatch:DescribeAlarms.
  def describe_alarms(environment, policy)
    sid = DESCRIBE_ALARMS['Sid']
    named, others = statements(policy).partition { |statement| statement['Sid'] == sid }
    problems = []
    if named.size != 1 || !describe_alarms_statement?(named.first)
      problems << "#{file(environment)}: expected exactly one #{sid} statement allowing only " \
                  "#{DESCRIBE_ALARMS['Action'].first} on only #{DESCRIBE_ALARMS['Resource'].first}"
    end
    problems + describe_alarms_elsewhere(environment, others)
  end

  def describe_alarms_elsewhere(environment, others)
    others.select { |statement| actions(statement).include?('cloudwatch:DescribeAlarms') }.map do |statement|
      "#{file(environment)}: #{statement['Sid']} allows cloudwatch:DescribeAlarms outside #{DESCRIBE_ALARMS['Sid']}"
    end
  end

  def missing_reads(environment, policy)
    resources(environment).flat_map do |kind, arns|
      arns.product(READS.fetch(kind)).reject { |arn, action| allows?(policy, action, arn) }
          .map { |arn, action| "#{file(environment)}: #{action} is not allowed on #{arn}" }
    end
  end

  def t4?(statement) = resources_of(statement) == ['*'] && (actions(statement) - T4_ACTIONS).empty?

  def foreign_names(environment, policy)
    allowed = allowed_resources(environment)
    statements(policy).reject { |statement| t4?(statement) || describe_alarms_statement?(statement) }
                      .flat_map do |statement|
      (resources_of(statement) - allowed).map do |arn|
        "#{file(environment)}: #{statement['Sid']} names #{arn}, not a #{environment} resource"
      end
    end
  end

  # No resource of the other environment, by ARN or by its greeter-http-<env> name.
  def other_environment(environment, policy)
    name = other(environment)
    # ARNs both environments use (the state bucket, the public ADOT layer) are not foreign.
    foreign = allowed_resources(name) - allowed_resources(environment)
    statements(policy).flat_map do |statement|
      resources_of(statement).select { |arn| foreign.include?(arn) || arn.include?("greeter-http-#{name}") }
                             .map { |arn| "#{file(environment)}: #{statement['Sid']} names #{name} #{arn}" }
    end
  end

  def read_action?(action)
    name = action.split(':', 2).last
    name.start_with?('Get', 'List', 'Describe') || action == 'apigateway:GET' || action == 'kms:Decrypt'
  end

  def writes(statement) = actions(statement).reject { |action| read_action?(action) }

  LAMBDA_UPDATES = %w[lambda:UpdateFunctionCode lambda:UpdateFunctionConfiguration].freeze

  # Lambda updates only on this environment's function; the only other writes
  # are PassRole, the state object actions, and Encrypt and CreateGrant on its
  # key through Lambda (CreateGrant only for AWS resources).
  def lambda_updates(environment)
    policy = policy(environment) or return missing(environment)
    function = resources(environment).fetch(:function)
    problems = statements(policy).flat_map do |statement|
      unexpected_writes(environment, statement) + update_scope(environment, statement, function) +
        kms_problems(environment, statement)
    end
    problems + LAMBDA_UPDATES.reject { |action| allows?(policy, action, function.first) }
                             .map { |action| "#{file(environment)}: #{action} is not allowed on #{function.first}" }
  end

  def unexpected_writes(environment, statement)
    (writes(statement) - WRITES).map { |action| "#{file(environment)}: #{statement['Sid']} allows the write #{action}" }
  end

  def update_scope(environment, statement, function)
    return [] unless writes(statement).intersect?(LAMBDA_UPDATES) && resources_of(statement) != function

    ["#{file(environment)}: #{statement['Sid']} updates #{resources_of(statement)}, expected exactly #{function}"]
  end

  def kms_problems(environment, statement)
    kms = writes(statement) & %w[kms:Encrypt kms:CreateGrant]
    return [] if kms.empty?

    key = resources(environment).fetch(:key)
    prefix = "#{file(environment)}: #{statement['Sid']}"
    problems = []
    scope = resources_of(statement)
    problems << "#{prefix} uses KMS on #{scope}, expected #{key}" unless scope == key
    unless statement.dig('Condition', 'StringEquals', 'kms:ViaService') == VIA_LAMBDA
      problems << "#{prefix} lacks StringEquals kms:ViaService #{VIA_LAMBDA}"
    end
    grant_flag = statement.dig('Condition', 'Bool', 'kms:GrantIsForAWSResource').to_s
    problems << "#{prefix} lacks Bool kms:GrantIsForAWSResource true" if kms.include?('kms:CreateGrant') &&
                                                                         grant_flag != 'true'
    problems
  end

  # State object actions only on this environment's state and lock; delete
  # only on the lock; list only on the bucket, with an s3:prefix on the key.
  def state(environment)
    policy = policy(environment) or return missing(environment)
    state_scope(environment, policy) + list_prefixes(environment, policy) + other_state(environment, policy)
  end

  def state_scope(environment, policy)
    objects = [state_object(environment), lock_object(environment)]
    # s3:ListBucket also reads the canary bucket (CanaryBucketRead in D4).
    buckets = [STATE_BUCKET_ARN] + resources(environment).fetch(:bucket)
    expected = { 's3:GetObject' => objects, 's3:PutObject' => objects,
                 's3:DeleteObject' => [lock_object(environment)], 's3:ListBucket' => buckets }
    expected.filter_map do |action, arns|
      found = statements(policy).select { |statement| actions(statement).include?(action) }
                                .flat_map { |statement| resources_of(statement) }
      "#{file(environment)}: #{action} covers #{found.sort}, expected #{arns.sort}" unless found.sort == arns.sort
    end
  end

  def list_prefixes(environment, policy)
    key = state_key(environment)
    on_state_bucket = statements(policy).select do |statement|
      actions(statement).include?('s3:ListBucket') && resources_of(statement).include?(STATE_BUCKET_ARN)
    end
    on_state_bucket.filter_map do |statement|
      prefixes = %w[StringLike StringEquals].flat_map { |op| Array(statement.dig('Condition', op, 's3:prefix')) }
      next unless prefixes.empty? || !prefixes.all? { |prefix| prefix.start_with?(key) }

      "#{file(environment)}: #{statement['Sid']} s3:prefix is #{prefixes}, expected only #{key}*"
    end
  end

  def other_state(environment, policy)
    names = statements(policy).flat_map { |statement| resources_of(statement) }
    ['greeter-http/shared.tfstate', state_key(other(environment))].flat_map do |key|
      names.grep(/#{Regexp.escape(key)}/).map { |arn| "#{file(environment)}: names #{arn}" }
    end
  end

  # No wildcard action, no create/delete-like action but the allowed three,
  # and no NotAction or NotResource.
  def no_delete_create_or_wildcard(environment)
    policy = policy(environment) or return missing(environment)
    problems = []
    statements(policy).each do |statement|
      sid = statement['Sid']
      %w[NotAction NotResource].each do |key|
        problems << "#{file(environment)}: #{sid} uses #{key}" if statement.key?(key)
      end
      actions(statement).each do |action|
        problems << "#{file(environment)}: #{sid} has the wildcard action #{action}" if action.include?('*')
        name = action.split(':', 2).last.to_s
        if name.start_with?(*FORBIDDEN_PREFIXES) && !ALLOWED_FORBIDDEN.include?(action)
          problems << "#{file(environment)}: #{sid} allows #{action}"
        end
      end
    end
    problems
  end

  # What each tag statement holds (tag-permissions design.md D1 to D3), from the
  # inventories through resources.
  def expected_tag_statements(environment)
    api = api_tag_arns(environment)
    {
      'TagOwnResources' => { 'Action' => TAG_ACTIONS, 'Resource' => tag_resources(environment) },
      'TagApiPatch' => { 'Action' => [API_TAG_ACTIONS.fetch('TagApiPatch')], 'Resource' => api },
      'TagApi' => { 'Action' => [API_TAG_ACTIONS.fetch('TagApi')], 'Resource' => api.map { |arn| tags_arn(arn) } }
    }
  end

  def tag_statements(policy, sid) = statements(policy).select { |statement| statement['Sid'] == sid }
  def missing_statement(environment, sid) = "#{file(environment)}: statement #{sid} is missing"

  # Each tag statement exists once, is Allow, and has exactly the expected
  # actions and resources, in any order (a missing, extra or repeated item is a
  # problem, so is a wildcard, an ARN of the other environment and a URL-encoded
  # /tags/ ARN).
  def tag_scope(environment, policy = policy(environment))
    return missing(environment) unless policy

    expected_tag_statements(environment).flat_map do |sid, expected|
      found = tag_statements(policy, sid)
      next [missing_statement(environment, sid)] if found.empty?

      prefix = "#{file(environment)}: #{sid}"
      once = found.size > 1 ? ["#{prefix} occurs #{found.size} times"] : []
      once + found.flat_map { |statement| statement_scope(environment, prefix, statement, expected) }
    end
  end

  def statement_scope(environment, prefix, statement, expected)
    problems = []
    if statement['Effect'] != 'Allow'
      problems << "#{prefix} has Effect #{statement['Effect'].inspect}, expected \"Allow\""
    end
    problems + list_problems(prefix, 'action', actions(statement), expected['Action']) +
      list_problems(prefix, 'resource', resources_of(statement), expected['Resource'], environment)
  end

  def list_problems(prefix, kind, actual, expected, environment = nil)
    (actual - expected).uniq.map { |item| "#{prefix} has an extra #{kind} #{item}#{item_hint(environment, item)}" } +
      (expected - actual).map { |item| "#{prefix} lacks the #{kind} #{item}" } +
      actual.tally.select { |_item, count| count > 1 }.keys.map { |item| "#{prefix} repeats the #{kind} #{item}" }
  end

  def item_hint(environment, item)
    return '' unless environment

    text = item.to_s
    return ' (wildcard)' if text.include?('*')
    return ' (URL-encoded)' if text.include?('%')

    foreign_item?(environment, text) ? " (resource of the #{other(environment)} environment)" : ''
  end

  def foreign_item?(environment, text)
    name = other(environment)
    (allowed_resources(name) - allowed_resources(environment)).include?(text) || text.include?("greeter-http-#{name}")
  end

  # Each tag statement carries exactly the conditions of TAG_CONDITION: the two
  # tag keys in any order, and Null only as the string "false". No other
  # statement may allow a tag action, apigateway:PATCH or apigateway:POST,
  # whatever its resource.
  def tag_conditions(environment, policy = policy(environment))
    return missing(environment) unless policy

    own = TAG_SIDS.flat_map do |sid|
      found = tag_statements(policy, sid)
      next [missing_statement(environment, sid)] if found.empty?

      found.flat_map { |statement| condition_problems("#{file(environment)}: #{sid}", statement['Condition']) }
    end
    own + other_tag_writes(environment, policy)
  end

  def condition_problems(prefix, condition)
    condition = {} unless condition.is_a?(Hash)
    extra = (condition.keys - TAG_CONDITION.keys).map { |operator| "#{prefix} has the extra condition #{operator}" }
    wrong = TAG_CONDITION.flat_map do |operator, expected|
      next ["#{prefix} lacks the condition #{operator}"] unless condition.key?(operator)

      operator_problems(prefix, operator, condition[operator], expected)
    end
    extra + wrong
  end

  def operator_problems(prefix, operator, actual, expected)
    return ["#{prefix} has the condition #{operator} #{actual.inspect}, expected #{expected}"] unless actual.is_a?(Hash)

    (actual.keys - expected.keys).map { |key| "#{prefix} has the extra condition key #{operator} #{key}" } +
      expected.flat_map { |key, value| value_problems(prefix, "#{operator} #{key}", actual[key], value) }
  end

  # A list matches in any order; a string only as the same string (so Null is
  # only "false", never the boolean false).
  def same_value?(actual, expected)
    return actual.is_a?(Array) && actual.sort_by(&:to_s) == expected.sort if expected.is_a?(Array)

    actual.is_a?(String) && actual == expected
  end

  def value_problems(prefix, label, actual, expected)
    return [] if same_value?(actual, expected)
    return ["#{prefix} has #{label} #{actual.inspect}, expected #{expected.inspect}"] unless expected.is_a?(Array)

    found = Array(actual)
    extra = (found - expected).uniq.map { |key| "#{prefix} has the extra tag key #{key} in #{label}" }
    lacking = (expected - found).map { |key| "#{prefix} lacks the tag key #{key} in #{label}" }
    repeated = found.tally.select { |_key, count| count > 1 }.keys.map { |key| "#{prefix} repeats the tag key #{key}" }
    extra + lacking + repeated
  end

  def tag_write_action?(action)
    TAG_WRITE_ACTIONS.any? { |tag_action| File.fnmatch?(action.to_s.downcase, tag_action.downcase) }
  end

  def other_tag_writes(environment, policy)
    statements(policy).reject { |statement| TAG_SIDS.include?(statement['Sid']) }.flat_map do |statement|
      actions(statement).select { |action| tag_write_action?(action) }.map do |action|
        "#{file(environment)}: #{statement['Sid']} allows #{action}, only #{TAG_SIDS.join(', ')} may allow a tag write"
      end
    end
  end

  # The statement of design.md D1, from the environment's inventory.
  def expected_canary_statement(environment)
    { 'Sid' => CANARY_SID, 'Effect' => 'Allow', 'Action' => [CANARY_ACTION],
      'Resource' => [inventory(environment).fetch('canary').fetch('ExecutionRoleArn')] }
  end

  # Exactly one PutCanaryRolePolicy statement: Allow, exactly iam:PutRolePolicy
  # on exactly this environment's canary role, with no Condition key (not even an
  # empty one). No other statement names iam:PutRolePolicy, and none holds an IAM
  # write besides iam:PassRole and iam:TagRole. An action that breaks both rules
  # is reported once. It never raises: a nil policy (no file) is reported as the
  # file missing, and {} or a policy without the statement as the statement missing.
  def canary_role_policy(environment, policy = policy(environment))
    return missing(environment) unless policy.is_a?(Hash)

    found = tag_statements(policy, CANARY_SID)
    own = found.empty? ? [missing_statement(environment, CANARY_SID)] : canary_statements(environment, found)
    own + canary_elsewhere(environment, policy)
  end

  def canary_statements(environment, found)
    prefix = "#{file(environment)}: #{CANARY_SID}"
    expected = expected_canary_statement(environment)
    once = found.size > 1 ? ["#{prefix} occurs #{found.size} times"] : []
    each = found.flat_map do |statement|
      statement_scope(environment, prefix, statement, expected) + canary_condition(prefix, statement)
    end
    once + each
  end

  def canary_condition(prefix, statement)
    return [] unless statement.key?('Condition')

    ["#{prefix} has the Condition #{statement['Condition'].inspect}, expected none"]
  end

  def canary_elsewhere(environment, policy)
    statements(policy).reject { |statement| statement['Sid'] == CANARY_SID }.flat_map do |statement|
      actions(statement).filter_map { |action| canary_elsewhere_problem(environment, statement['Sid'], action) }
    end
  end

  def canary_elsewhere_problem(environment, sid, action)
    prefix = "#{file(environment)}: #{sid} allows"
    if names_canary_action?(action)
      "#{prefix} #{action}, only #{CANARY_SID} may allow #{CANARY_ACTION}"
    elsif iam_write?(action)
      "#{prefix} the IAM write #{action}, the only IAM writes besides #{CANARY_ACTION} in #{CANARY_SID} " \
        "are #{IAM_WRITES_BESIDES_CANARY.join(' and ')}"
    end
  end

  # An action that allows iam:PutRolePolicy: the action itself, iam:Put*, iam:*, *.
  def names_canary_action?(action) = File.fnmatch?(action.to_s.downcase, CANARY_ACTION.downcase)

  def iam_write?(action)
    name = action.to_s.downcase
    name.start_with?('iam:') && !name.delete_prefix('iam:').start_with?('get', 'list') &&
      !IAM_WRITES_BESIDES_CANARY.map(&:downcase).include?(name)
  end

  # No untag action, no s3:PutBucketTagging (it replaces all tags and has no tag
  # key condition) and no apigateway: action but GET, PATCH and POST.
  def untag(environment, policy = policy(environment))
    return missing(environment) unless policy

    statements(policy).flat_map do |statement|
      actions(statement).filter_map do |action|
        reason = untag_reason(action)
        "#{file(environment)}: #{statement['Sid']} allows #{action}, #{reason}" if reason
      end
    end
  end

  def untag_reason(action)
    name = action.to_s.downcase
    return 'an untag action' if name.split(':', 2).last.to_s.start_with?('untag')
    return 's3:PutBucketTagging replaces all tags' if File.fnmatch?(name, 's3:putbuckettagging')
    return unless name.start_with?('apigateway:') && !API_ACTIONS.include?(action)

    'an apigateway: action other than GET, PATCH and POST'
  end

  # Fewer than 10,240 characters without whitespace (the IAM limit of an inline
  # role policy), counted on the text of the file.
  def size(environment, text = file_text(environment))
    return missing(environment) unless text

    count = text.gsub(/\s/, '').length
    return [] if count < SIZE_LIMIT

    ["#{file(environment)}: has #{count} characters without whitespace, expected fewer than #{SIZE_LIMIT}"]
  end

  def file_text(environment)
    path = File.join(ROOT, file(environment))
    File.exist?(path) ? File.read(path) : nil
  end
end
