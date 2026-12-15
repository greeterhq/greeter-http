# frozen_string_literal: true

# Exact expectations for the IAM policies the add-slos change adds or changes, and
# functions that return what differs. Each function returns an Array of messages
# naming the file and the extra or missing item (empty when exact).
module SloIamCheck # rubocop:disable Metrics/ModuleLength
  CD_FILE = 'infra/cd-deploy-policy.json'
  REPORT_FILE = 'infra/slo-report-policy.json'
  TRUST_FILE = 'infra/slo-report-trust-policy.json'
  SLO_SIDS = %w[CloudWatchAlarms CloudWatchSloDashboard CloudWatchListDashboards].freeze
  PROVIDER = 'arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com'
  # The immutable subject GitHub sends for this repository (use_immutable_subject: true).
  SUBJECT = 'repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main'
  OLD_SUBJECT = 'repo:greeterhq/greeter-http:ref:refs/heads/main'
  ALARM_ACTIONS = %w[
    cloudwatch:PutMetricAlarm cloudwatch:PutCompositeAlarm cloudwatch:DeleteAlarms cloudwatch:DescribeAlarms
    cloudwatch:TagResource cloudwatch:UntagResource cloudwatch:ListTagsForResource
  ].freeze
  DASHBOARD_ACTIONS = %w[cloudwatch:PutDashboard cloudwatch:GetDashboard cloudwatch:DeleteDashboards].freeze
  DASHBOARDS = %w[
    arn:aws:cloudwatch::757721680185:dashboard/greeter-http-stage-slo
    arn:aws:cloudwatch::757721680185:dashboard/greeter-http-prod-slo
  ].freeze
  FORBIDDEN_KEYS = %w[Condition NotAction NotResource NotPrincipal].freeze

  module_function

  def golden_report_policy
    { 'Version' => '2012-10-17',
      'Statement' => [{ 'Sid' => 'ReadSloMetrics', 'Effect' => 'Allow',
                        'Action' => ['cloudwatch:GetMetricData'], 'Resource' => '*' }] }
  end

  def golden_trust_policy
    { 'Version' => '2012-10-17',
      'Statement' => [{ 'Effect' => 'Allow', 'Principal' => { 'Federated' => PROVIDER },
                        'Action' => 'sts:AssumeRoleWithWebIdentity',
                        'Condition' => { 'StringEquals' => {
                          'token.actions.githubusercontent.com:aud' => 'sts.amazonaws.com',
                          'token.actions.githubusercontent.com:sub' => SUBJECT
                        } } }] }
  end

  def golden_cd_statements
    [
      { 'Sid' => 'CloudWatchAlarms', 'Effect' => 'Allow', 'Action' => ALARM_ACTIONS, 'Resource' => '*' },
      { 'Sid' => 'CloudWatchSloDashboard', 'Effect' => 'Allow', 'Action' => DASHBOARD_ACTIONS,
        'Resource' => DASHBOARDS },
      { 'Sid' => 'CloudWatchListDashboards', 'Effect' => 'Allow', 'Action' => ['cloudwatch:ListDashboards'],
        'Resource' => '*' }
    ]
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

  def cd_statement(policy, sid)
    expected = golden_cd_statements.find { |s| s['Sid'] == sid }
    statement_problems(CD_FILE, sid, statement(policy, sid), expected)
  end

  def cloudwatch_alarms(policy) = cd_statement(policy, 'CloudWatchAlarms')
  def dashboard(policy) = cd_statement(policy, 'CloudWatchSloDashboard')
  def list_dashboards(policy) = cd_statement(policy, 'CloudWatchListDashboards')

  def other_statements(policy, frozen_others)
    others = Array(policy['Statement']).reject { |s| SLO_SIDS.include?(s['Sid']) }
    return [] if others == frozen_others

    changed = (others - frozen_others).map { |s| s['Sid'] }
    removed = (frozen_others - others).map { |s| s['Sid'] }
    [
      "#{CD_FILE}: statements differ from their frozen copy " \
      "(changed or added: #{changed.inspect}, removed: #{removed.inspect})"
    ]
  end

  def permissions(policy)
    statements = Array(policy['Statement'])
    problems = []
    problems << "#{REPORT_FILE}: has #{statements.size} statements, expected 1" unless statements.size == 1
    expected = golden_report_policy['Statement'].first
    problems + statement_problems(REPORT_FILE, 'the statement', statements.first, expected)
  end

  def trust(policy)
    statements = Array(policy['Statement'])
    problems = []
    problems << "#{TRUST_FILE}: has #{statements.size} statements, expected 1" unless statements.size == 1
    return problems if statements.empty?

    problems + trust_statement_problems(statements.first)
  end

  def trust_statement_problems(stmt) # rubocop:disable Metrics/AbcSize
    problems = []
    problems << "#{TRUST_FILE}: Effect is #{stmt['Effect']}" unless stmt['Effect'] == 'Allow'
    unless stmt['Principal'] == { 'Federated' => PROVIDER }
      problems << "#{TRUST_FILE}: Principal is #{stmt['Principal']}"
    end
    unless Array(stmt['Action']) == ['sts:AssumeRoleWithWebIdentity']
      problems << "#{TRUST_FILE}: Action is #{stmt['Action']}"
    end
    expected = golden_trust_policy['Statement'].first['Condition']
    condition = stmt['Condition'] || {}
    unless condition.keys == ['StringEquals']
      problems << "#{TRUST_FILE}: condition operators are #{condition.keys}, expected [\"StringEquals\"]"
    end
    actual = condition['StringEquals'] || {}
    problems += diff(TRUST_FILE, 'the condition', 'key', actual.keys, expected['StringEquals'].keys)
    expected['StringEquals'].each do |key, value|
      if actual.key?(key) && actual[key] != value
        problems << "#{TRUST_FILE}: condition #{key} is #{actual[key].inspect}, expected #{value}"
      end
    end
    problems
  end
end
