# frozen_string_literal: true

require 'json'
require_relative 'cd_deploy_policy_check'

# Expectations for infra/terraform/shared/policies/drift.json (detect-drift
# design.md D2), derived from both environments' inventories through
# CdDeployPolicyCheck, so the drift policy and the CD policies cannot disagree
# on what a plan reads. Each check returns an Array of messages naming what is
# wrong (empty when the policy is right).
module DriftPolicyCheck # rubocop:disable Metrics/ModuleLength
  ROOT = CdDeployPolicyCheck::ROOT
  FILE = 'infra/terraform/shared/policies/drift.json'
  ENVIRONMENTS = CdDeployPolicyCheck::ENVIRONMENTS
  STATE_BUCKET_ARN = CdDeployPolicyCheck::STATE_BUCKET_ARN
  SIDS = %w[StateList StateObjects LambdaRead LambdaLayer IamRead KmsRead KmsDecryptForLambda DynamoDbRead
            LogsRead LogsDescribe ApiRead SnsRead CloudWatchAlarms CloudWatchDescribeAlarms
            CloudWatchSloDashboard CanaryBucketRead CanaryRead].freeze
  STAR_ACTIONS = CdDeployPolicyCheck::T4_ACTIONS
  READ_PREFIXES = %w[Get List Describe].freeze
  READ_EXCEPTIONS = %w[apigateway:GET kms:Decrypt].freeze

  module_function

  def policy
    path = File.join(ROOT, FILE)
    File.exist?(path) ? JSON.parse(File.read(path)) : nil
  end

  def missing = ["#{FILE} is missing"]
  def statements(policy) = Array(policy['Statement'])
  def actions(statement) = Array(statement['Action'])
  def resources_of(statement) = Array(statement['Resource'])
  def statement(policy, sid) = statements(policy).find { |s| s['Sid'] == sid }

  def describe_alarms_statement = CdDeployPolicyCheck::DESCRIBE_ALARMS
  def state_objects = ENVIRONMENTS.map { |environment| CdDeployPolicyCheck.state_object(environment) }
  def state_keys = ENVIRONMENTS.map { |environment| CdDeployPolicyCheck.state_key(environment) }

  # Every ARN a drift statement may name: both environments' resources and
  # both service state objects, and the state bucket.
  def allowed_resources
    ENVIRONMENTS.flat_map { |environment| CdDeployPolicyCheck.resources(environment).values.flatten } +
      state_objects + [STATE_BUCKET_ARN]
  end

  def allows?(policy, action, resource) = CdDeployPolicyCheck.allows?(policy, action, resource)

  def star_statement?(statement) = resources_of(statement) == ['*'] && (actions(statement) - STAR_ACTIONS).empty?

  def describe_alarms?(statement)
    expected = describe_alarms_statement
    statement['Sid'] == expected['Sid'] && actions(statement) == expected['Action'] &&
      resources_of(statement) == expected['Resource']
  end

  # Every resource of both environments is covered by the reads its type
  # needs, DescribeAlarms comes from CloudWatchDescribeAlarms, and no
  # statement but LogsDescribe and CloudWatchDescribeAlarms names an ARN
  # outside both environments' resources and state.
  def reads
    policy = self.policy or return missing
    missing_reads(policy) + describe_alarms_reads(policy) + foreign_names(policy)
  end

  def missing_reads(policy)
    ENVIRONMENTS.flat_map do |environment|
      CdDeployPolicyCheck.resources(environment).flat_map do |kind, arns|
        arns.product(CdDeployPolicyCheck::READS.fetch(kind)).reject { |arn, action| allows?(policy, action, arn) }
            .map { |arn, action| "#{FILE}: #{action} is not allowed on #{arn}" }
      end
    end
  end

  def describe_alarms_reads(policy)
    return [] if statements(policy).any? { |s| describe_alarms?(s) }

    ["#{FILE}: no #{describe_alarms_statement['Sid']} statement allows cloudwatch:DescribeAlarms on " \
     "#{describe_alarms_statement['Resource'].first}"]
  end

  def foreign_names(policy)
    allowed = allowed_resources
    statements(policy).reject { |s| star_statement?(s) || describe_alarms?(s) }.flat_map do |s|
      (resources_of(s) - allowed).map { |arn| "#{FILE}: #{s['Sid']} names #{arn}, not a stage or prod resource" }
    end
  end

  # Exactly the Sids of design.md D2, every statement Allow, and
  # CloudWatchDescribeAlarms equal to the same statement of both CD policies.
  def statements_exact
    policy = self.policy or return missing
    sid_problems(statements(policy).map { |s| s['Sid'] }) +
      statements(policy).reject { |s| s['Effect'] == 'Allow' }.map { |s| "#{FILE}: #{s['Sid']} is not Allow" } +
      describe_alarms_equal(policy)
  end

  def sid_problems(sids)
    (sids - SIDS).map { |sid| "#{FILE}: has an extra statement #{sid}" } +
      (SIDS - sids).map { |sid| "#{FILE}: lacks the statement #{sid}" } +
      sids.tally.select { |_sid, count| count > 1 }.keys.map { |sid| "#{FILE}: repeats #{sid}" }
  end

  def describe_alarms_equal(policy)
    ours = statement(policy, describe_alarms_statement['Sid'])
    ENVIRONMENTS.filter_map do |environment|
      theirs = statement(CdDeployPolicyCheck.policy(environment) || {}, describe_alarms_statement['Sid'])
      next if ours && ours == theirs

      "#{FILE}: CloudWatchDescribeAlarms differs from the one in #{CdDeployPolicyCheck.file(environment)}"
    end
  end

  # GetObject on exactly the two service state objects; ListBucket on the
  # state bucket (with an s3:prefix on those two keys) and the two canary
  # buckets; no lock file and no shared state.
  def state
    policy = self.policy or return missing
    get_object(policy) + list_bucket(policy) + list_prefixes(policy) + forbidden_state(policy)
  end

  def covered(policy, action)
    statements(policy).select { |s| actions(s).include?(action) }.flat_map { |s| resources_of(s) }.sort
  end

  def get_object(policy)
    found = covered(policy, 's3:GetObject')
    found == state_objects.sort ? [] : ["#{FILE}: s3:GetObject covers #{found}, expected #{state_objects.sort}"]
  end

  def list_bucket(policy)
    buckets = ([STATE_BUCKET_ARN] +
               ENVIRONMENTS.flat_map { |e| CdDeployPolicyCheck.resources(e).fetch(:bucket) }).sort
    found = covered(policy, 's3:ListBucket')
    found == buckets ? [] : ["#{FILE}: s3:ListBucket covers #{found}, expected #{buckets}"]
  end

  def list_prefixes(policy)
    on_state = statements(policy).select do |s|
      actions(s).include?('s3:ListBucket') && resources_of(s).include?(STATE_BUCKET_ARN)
    end
    on_state.filter_map do |s|
      prefixes = %w[StringLike StringEquals].flat_map { |op| Array(s.dig('Condition', op, 's3:prefix')) }
      next if prefixes_cover_state_keys?(prefixes)

      "#{FILE}: #{s['Sid']} s3:prefix is #{prefixes}, expected only #{state_keys.map { |key| "#{key}*" }}"
    end
  end

  # Every prefix is one of the two state keys, and each key has a prefix.
  def prefixes_cover_state_keys?(prefixes)
    owner = ->(prefix) { state_keys.find { |key| prefix.start_with?(key) } }
    prefixes.all?(&owner) && prefixes.map(&owner).uniq.sort == state_keys.sort
  end

  def forbidden_state(policy)
    statements(policy).flat_map do |s|
      resources_of(s).select { |arn| arn.include?('.tflock') || arn.include?('greeter-http/shared.tfstate') }
                     .map { |arn| "#{FILE}: #{s['Sid']} names #{arn}" }
    end
  end

  # Only reads; kms:Decrypt only on the two keys, through Lambda; no wildcard
  # action, NotAction or NotResource.
  def no_write
    policy = self.policy or return missing
    statements(policy).flat_map { |s| statement_writes(s) + kms_decrypt(s) + shape(s) }
  end

  def read_action?(action)
    READ_EXCEPTIONS.include?(action) || action.split(':', 2).last.to_s.start_with?(*READ_PREFIXES)
  end

  def statement_writes(statement)
    actions(statement).reject { |action| read_action?(action) }
                      .map { |action| "#{FILE}: #{statement['Sid']} allows the non-read action #{action}" }
  end

  def kms_decrypt(statement)
    return [] unless actions(statement).include?('kms:Decrypt')

    keys = ENVIRONMENTS.flat_map { |e| CdDeployPolicyCheck.resources(e).fetch(:key) }.sort
    problems = []
    unless resources_of(statement).sort == keys
      problems << "#{FILE}: #{statement['Sid']} uses kms:Decrypt on #{resources_of(statement)}, expected #{keys}"
    end
    via = statement.dig('Condition', 'StringEquals', 'kms:ViaService')
    unless via == CdDeployPolicyCheck::VIA_LAMBDA
      problems << "#{FILE}: #{statement['Sid']} lacks StringEquals kms:ViaService #{CdDeployPolicyCheck::VIA_LAMBDA}"
    end
    problems
  end

  def shape(statement)
    problems = %w[NotAction NotResource].select { |key| statement.key?(key) }
                                        .map { |key| "#{FILE}: #{statement['Sid']} uses #{key}" }
    problems + actions(statement).select { |action| action.include?('*') }
                                 .map { |action| "#{FILE}: #{statement['Sid']} has the wildcard action #{action}" }
  end
end
