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

  # Write actions a policy may hold at all (design.md D4).
  WRITES = %w[lambda:UpdateFunctionCode lambda:UpdateFunctionConfiguration iam:PassRole s3:PutObject
              s3:DeleteObject kms:Encrypt kms:CreateGrant].freeze
  FORBIDDEN_PREFIXES = %w[Create Delete Remove Detach Put Schedule Disable].freeze
  ALLOWED_FORBIDDEN = %w[s3:PutObject s3:DeleteObject kms:CreateGrant].freeze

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

  # Every ARN a statement of this environment's policy may name.
  def allowed_resources(environment)
    resources(environment).values.flatten +
      [STATE_BUCKET_ARN, state_object(environment), lock_object(environment)]
  end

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
end
