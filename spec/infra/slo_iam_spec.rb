# frozen_string_literal: true

require 'spec_helper'
require 'json'
require_relative '../support/slo_iam_check'

# Red tests for the add-slos change (capability: slo-iam-policies).
#
# The real-file examples compare infra/cd-deploy-policy.json,
# infra/slo-report-policy.json and infra/slo-report-trust-policy.json with the
# exact content in SloIamCheck. The failure-path examples add one extra item to a
# copy of the expected content, so "an extra grant fails rspec" is itself tested.
# bin/iam-check is not involved: it covers only the function role.
RSpec.describe 'SLO IAM policies' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:others) { JSON.parse(File.read(File.join(root, 'spec', 'fixtures', 'slo', 'cd-deploy-policy-others.json'))) }
  let(:golden_cd) { { 'Statement' => SloIamCheck.golden_cd_statements } }

  def real(relative)
    path = File.join(root, relative)
    expect(File).to exist(path), "#{relative} does not exist yet"
    JSON.parse(File.read(path))
  end

  def copy(object)
    Marshal.load(Marshal.dump(object))
  end

  it 'gives CloudWatchAlarms its current six actions plus PutCompositeAlarm on *',
     requirement: 'the-cd-role-has-exactly-the-cloudwatch-permissions-the-slo-resources-need',
     scenario: 'cloudwatchalarms-gains-only-putcompositealarm' do
    expect(SloIamCheck.cloudwatch_alarms(real(SloIamCheck::CD_FILE))).to eq([])
  end

  it 'gives CloudWatchSloDashboard the three dashboard actions on exactly the two -slo dashboards',
     requirement: 'the-cd-role-has-exactly-the-cloudwatch-permissions-the-slo-resources-need',
     scenario: 'the-dashboard-statement-is-exact' do
    expect(SloIamCheck.dashboard(real(SloIamCheck::CD_FILE))).to eq([])
  end

  it 'gives CloudWatchListDashboards exactly cloudwatch:ListDashboards on *',
     requirement: 'the-cd-role-has-exactly-the-cloudwatch-permissions-the-slo-resources-need',
     scenario: 'the-list-statement-is-exact' do
    expect(SloIamCheck.list_dashboards(real(SloIamCheck::CD_FILE))).to eq([])
  end

  it 'leaves every other statement equal to its frozen copy',
     requirement: 'the-cd-role-has-exactly-the-cloudwatch-permissions-the-slo-resources-need',
     scenario: 'other-statements-of-the-cd-policy-are-untouched' do
    policy = real(SloIamCheck::CD_FILE)

    expect(SloIamCheck.other_statements(policy, others)).to eq([])
    expect(policy['Statement'].flat_map(&:keys) & SloIamCheck::FORBIDDEN_KEYS).to be_empty
  end

  it 'has exactly one statement: Allow cloudwatch:GetMetricData on *',
     requirement: 'the-report-role-has-read-only-permissions',
     scenario: 'the-permissions-policy-is-exact' do
    policy = real(SloIamCheck::REPORT_FILE)

    expect(policy['Version']).to eq('2012-10-17')
    expect(SloIamCheck.permissions(policy)).to eq([])
  end

  it 'trusts only the GitHub OIDC provider for this repository\'s main branch, by its immutable subject',
     requirement: 'the-report-role-trusts-only-this-repository-s-main-branch',
     scenario: 'the-trust-policy-is-exact' do
    policy = real(SloIamCheck::TRUST_FILE)

    expect(policy['Version']).to eq('2012-10-17')
    expect(SloIamCheck.trust(policy)).to eq([])
  end

  it 'fails when the sub is the old repository subject, naming the condition, the value found and the one expected',
     requirement: 'the-report-role-trusts-only-this-repository-s-main-branch',
     scenario: 'the-old-repository-subject-is-rejected' do
    sub = 'token.actions.githubusercontent.com:sub'
    old = copy(SloIamCheck.golden_trust_policy)
    old['Statement'].first['Condition']['StringEquals'][sub] = SloIamCheck::OLD_SUBJECT

    expect(SloIamCheck.trust(old)).to include(a_string_including(sub, SloIamCheck::OLD_SUBJECT, SloIamCheck::SUBJECT))
    expect(real(SloIamCheck::TRUST_FILE).dig('Statement', 0, 'Condition', 'StringEquals', sub))
      .not_to eq(SloIamCheck::OLD_SUBJECT)
  end

  describe 'the failure path, on copies of the expected content' do
    it 'finds no problem in the expected content itself' do
      expect(SloIamCheck.permissions(SloIamCheck.golden_report_policy)).to eq([])
      expect(SloIamCheck.trust(SloIamCheck.golden_trust_policy)).to eq([])
      expect(SloIamCheck.cloudwatch_alarms(golden_cd)).to eq([])
      expect(SloIamCheck.dashboard(golden_cd)).to eq([])
      expect(SloIamCheck.list_dashboards(golden_cd)).to eq([])
    end

    it 'fails for an extra action, naming the file and the action',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'an-extra-action-fails' do
      report = copy(SloIamCheck.golden_report_policy)
      report['Statement'].first['Action'] << 'cloudwatch:GetMetricStatistics'
      cd = copy(golden_cd)
      SloIamCheck.statement(cd, 'CloudWatchSloDashboard')['Action'] << 'cloudwatch:PutMetricStream'

      expect(SloIamCheck.permissions(report)).to include(a_string_including('slo-report-policy.json',
'cloudwatch:GetMetricStatistics'))
      expect(SloIamCheck.dashboard(cd)).to include(a_string_including('cd-deploy-policy.json',
'cloudwatch:PutMetricStream'))
    end

    it 'fails for an extra resource, naming the statement and the resource',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'an-extra-resource-fails' do
      cd = copy(golden_cd)
      SloIamCheck.statement(cd, 'CloudWatchSloDashboard')['Resource'] << 'arn:aws:cloudwatch::757721680185:dashboard/*'

      expect(SloIamCheck.dashboard(cd)).to include(a_string_including('CloudWatchSloDashboard',
                                                                      'arn:aws:cloudwatch::757721680185:dashboard/*'))
    end

    it 'fails for a second statement, naming the file',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'an-extra-statement-fails' do
      report = copy(SloIamCheck.golden_report_policy)
      report['Statement'] << { 'Effect' => 'Allow', 'Action' => ['cloudwatch:ListMetrics'], 'Resource' => '*' }
      trust = copy(SloIamCheck.golden_trust_policy)
      trust['Statement'] << copy(trust['Statement'].first)

      expect(SloIamCheck.permissions(report)).to include(a_string_including('slo-report-policy.json', '2 statements'))
      expect(SloIamCheck.trust(trust)).to include(a_string_including('slo-report-trust-policy.json', '2 statements'))
    end

    it 'fails for a wildcard sub, StringLike, a missing aud or an extra condition key, naming the condition',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'a-looser-trust-condition-fails' do
      sub = 'token.actions.githubusercontent.com:sub'
      wildcard = copy(SloIamCheck.golden_trust_policy)
      wildcard['Statement'].first['Condition']['StringEquals'][sub] = 'repo:greeterhq/greeter-http:*'
      like = copy(SloIamCheck.golden_trust_policy)
      like['Statement'].first['Condition'] = { 'StringLike' => like['Statement'].first['Condition']['StringEquals'] }
      no_aud = copy(SloIamCheck.golden_trust_policy)
      no_aud['Statement'].first['Condition']['StringEquals'].delete('token.actions.githubusercontent.com:aud')
      extra = copy(SloIamCheck.golden_trust_policy)
      extra['Statement'].first['Condition']['StringEquals']['token.actions.githubusercontent.com:iss'] = 'x'

      expect(SloIamCheck.trust(wildcard)).to include(a_string_including(sub, 'repo:greeterhq/greeter-http:*'))
      expect(SloIamCheck.trust(like)).to include(a_string_including('StringLike'))
      expect(SloIamCheck.trust(no_aud)).to include(a_string_including('aud'))
      expect(SloIamCheck.trust(extra)).to include(a_string_including('iss'))
    end
  end
end
