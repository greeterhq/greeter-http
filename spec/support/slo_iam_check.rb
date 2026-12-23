# frozen_string_literal: true

require 'json'

# Exact expectations for the SLO parts of the IAM policies in
# infra/terraform/shared (adopt-shared-roles), and functions that return what
# differs. Each function returns an Array of messages naming the file and the
# extra or missing item (empty when exact).
module SloIamCheck # rubocop:disable Metrics/ModuleLength
  ROOT = File.expand_path('../..', __dir__)
  REPORT_FILE = 'infra/terraform/shared/policies/slo-report.json'
  TFVARS_FILE = 'infra/terraform/shared/shared.tfvars'
  ENVIRONMENTS = %w[prod stage].freeze
  SLO_SIDS = %w[CloudWatchAlarms CloudWatchDescribeAlarms CloudWatchSloDashboard].freeze
  PROVIDER = 'arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com'
  # The immutable subject GitHub sends for this repository (use_immutable_subject: true).
  SUBJECT = 'repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main'
  OLD_SUBJECT = 'repo:greeterhq/greeter-http:ref:refs/heads/main'
  ALARM_ACTIONS = %w[cloudwatch:ListTagsForResource].freeze
  # read-composite-alarms design.md D1: CloudTrail records the composite
  # alarms' DescribeAlarms denial on alarm:*, so it has its own statement.
  DESCRIBE_ALARMS_ACTIONS = %w[cloudwatch:DescribeAlarms].freeze
  DESCRIBE_ALARMS_RESOURCE = 'arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*'
  DASHBOARD_ACTIONS = %w[cloudwatch:GetDashboard].freeze
  # tag-permissions design.md D1: the one cloudwatch: action outside the SLO
  # statements, in the statement that tags the environment's resources.
  TAG_SID = 'TagOwnResources'
  TAG_ACTION = 'cloudwatch:TagResource'
  FORBIDDEN_KEYS = %w[Condition NotAction NotResource NotPrincipal].freeze

  module_function

  def cd_file(environment) = "infra/terraform/shared/policies/cd-deploy-#{environment}.json"

  def inventory(name)
    JSON.parse(File.read(File.join(ROOT, 'infra', 'terraform', 'inventory', "#{name}.json")))
  end

  def alarm_arns(environment)
    inventory("greeter-http-#{environment}").fetch('alarms').values_at('MetricAlarms', 'CompositeAlarms')
                                            .flatten.map { |alarm| alarm.fetch('AlarmArn') }
  end

  def dashboard_arn(environment) = "arn:aws:cloudwatch::757721680185:dashboard/greeter-http-#{environment}-slo"

  def golden_report_policy
    { 'Version' => '2012-10-17',
      'Statement' => [{ 'Sid' => 'ReadSloMetrics', 'Effect' => 'Allow',
                        'Action' => ['cloudwatch:GetMetricData'], 'Resource' => '*' }] }
  end

  def live_report_policy
    inventory('shared').fetch('slo_report_role').fetch('inline_policies').fetch('greeter-http-slo-report')
  end

  def live_report_subject
    trust = inventory('shared').fetch('slo_report_role').fetch('role').fetch('AssumeRolePolicyDocument')
    trust.fetch('Statement').first.dig('Condition', 'StringEquals', 'token.actions.githubusercontent.com:sub')
  end

  def golden_cd_statements(environment)
    [
      { 'Sid' => 'CloudWatchAlarms', 'Effect' => 'Allow', 'Action' => ALARM_ACTIONS,
        'Resource' => alarm_arns(environment) },
      { 'Sid' => 'CloudWatchDescribeAlarms', 'Effect' => 'Allow', 'Action' => DESCRIBE_ALARMS_ACTIONS,
        'Resource' => [DESCRIBE_ALARMS_RESOURCE] },
      { 'Sid' => 'CloudWatchSloDashboard', 'Effect' => 'Allow', 'Action' => DASHBOARD_ACTIONS,
        'Resource' => [dashboard_arn(environment)] }
    ]
  end

  def golden_cd_policy(environment)
    { 'Version' => '2012-10-17', 'Statement' => golden_cd_statements(environment) }
  end

  def statement(policy, sid)
    Array(policy['Statement']).find { |s| s['Sid'] == sid }
  end

  def diff(file, label, kind, actual, expected)
    actual = Array(actual)
    expected = Array(expected)
    (actual - expected).map { |item| "#{file}: #{label} has an extra #{kind} #{item}" } +
      (expected - actual).map { |item| "#{file}: #{label} lacks the #{kind} #{item}" }
  end

  def statement_problems(file, label, actual, expected)
    return ["#{file}: statement #{label} is missing"] if actual.nil?

    problems = diff(file, label, 'action', actual['Action'], expected['Action'])
    problems += diff(file, label, 'resource', actual['Resource'], expected['Resource'])
    problems << "#{file}: #{label} has Effect #{actual['Effect']}" unless actual['Effect'] == 'Allow'
    (actual.keys & FORBIDDEN_KEYS).each { |key| problems << "#{file}: #{label} has a #{key}" }
    problems
  end

  def cd_statement(policy, environment, sid)
    expected = golden_cd_statements(environment).find { |s| s['Sid'] == sid }
    statement_problems(cd_file(environment), sid, statement(policy, sid), expected)
  end

  def cloudwatch_alarms(policy, environment) = cd_statement(policy, environment, 'CloudWatchAlarms')
  def describe_alarms(policy, environment) = cd_statement(policy, environment, 'CloudWatchDescribeAlarms')
  def dashboard(policy, environment) = cd_statement(policy, environment, 'CloudWatchSloDashboard')

  # No statement but the three SLO statements names a cloudwatch: action, except
  # TagOwnResources (tag-permissions design.md D1), and only for exactly
  # cloudwatch:TagResource: any other cloudwatch: action in it is a problem.
  def other_cloudwatch(policy, environment)
    Array(policy['Statement']).reject { |s| SLO_SIDS.include?(s['Sid']) }.flat_map do |s|
      Array(s['Action']).grep(/\Acloudwatch:/).reject { |action| tag_action?(s, action) }.map do |action|
        "#{cd_file(environment)}: #{s['Sid'].inspect} has the CloudWatch action #{action}"
      end
    end
  end

  def tag_action?(statement, action)
    statement['Sid'] == TAG_SID && action == TAG_ACTION
  end

  def permissions(policy)
    statements = Array(policy['Statement'])
    problems = []
    problems << "#{REPORT_FILE}: has #{statements.size} statements, expected 1" unless statements.size == 1
    expected = golden_report_policy['Statement'].first
    problems + statement_problems(REPORT_FILE, 'the statement', statements.first, expected)
  end

  # The report role's subjects: exactly the immutable main-branch subject.
  def subjects(values)
    values = Array(values)
    problems = []
    problems << "#{TFVARS_FILE}: slo_report_subjects has #{values.size} subjects, expected 1" unless values.size == 1
    values.each do |subject|
      next if subject == SUBJECT

      problems << "#{TFVARS_FILE}: slo_report_subjects has the subject #{subject}, expected #{SUBJECT}"
    end
    problems
  end

  # The string and list-of-string values of shared.tfvars.
  def tfvars
    text = File.read(File.join(ROOT, TFVARS_FILE)).gsub(/^\s*#.*$/, '')
    values = {}
    text.scan(/^\s*(\w+)\s*=\s*("(?:[^"\\]|\\.)*"|\[[^\]]*\]|null)/m) do |name, raw|
      values[name] = case raw
                     when 'null' then nil
                     when /\A\[/ then raw.scan(/"((?:[^"\\]|\\.)*)"/).flatten
                     else raw[1...-1]
                     end
    end
    values
  end
end
