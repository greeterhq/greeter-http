# frozen_string_literal: true

require 'spec_helper'
require 'json'
require_relative '../support/slo_iam_check'

# Tests for the slo-iam-policies capability, as adopt-shared-roles changes it.
#
# The real-file examples compare the two CD policies and the report policy in
# infra/terraform/shared/policies/, and the report role's subjects in
# shared.tfvars, with the exact content in SloIamCheck. The failure-path
# examples add one extra item to a copy of the expected content, so "an extra
# grant fails rspec" is itself tested. The trust policy itself is built by the
# github-oidc-role module from those subjects.
RSpec.describe 'SLO IAM policies' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:environments) { SloIamCheck::ENVIRONMENTS }

  def real(relative)
    path = File.join(root, relative)
    expect(File).to exist(path), "#{relative} does not exist yet"
    JSON.parse(File.read(path))
  end

  def tfvars
    expect(File).to exist(File.join(root, SloIamCheck::TFVARS_FILE)), "#{SloIamCheck::TFVARS_FILE} does not exist yet"
    SloIamCheck.tfvars
  end

  def copy(object)
    Marshal.load(Marshal.dump(object))
  end

  describe 'each CD policy' do
    it 'gives CloudWatchAlarms ListTagsForResource on exactly its nine alarms, and DescribeAlarms only on alarm:*',
       requirement: 'each-cd-role-can-only-read-its-own-environment-s-slo-resources',
       scenario: 'the-alarm-statement-is-exact' do
      expect(environments.map { |env| SloIamCheck.alarm_arns(env).size }).to eq([9, 9])
      problems = environments.flat_map do |env|
        policy = real(SloIamCheck.cd_file(env))
        SloIamCheck.cloudwatch_alarms(policy, env) + SloIamCheck.describe_alarms(policy, env)
      end

      expect(problems).to eq([])
    end

    it 'gives CloudWatchSloDashboard cloudwatch:GetDashboard on exactly its environment\'s dashboard',
       requirement: 'each-cd-role-can-only-read-its-own-environment-s-slo-resources',
       scenario: 'the-dashboard-statement-is-exact' do
      problems = environments.flat_map { |env| SloIamCheck.dashboard(real(SloIamCheck.cd_file(env)), env) }

      expect(problems).to eq([])
    end

    it 'names no cloudwatch: action outside the three SLO statements, but cloudwatch:TagResource in TagOwnResources',
       requirement: 'each-cd-role-can-only-read-its-own-environment-s-slo-resources',
       scenario: 'no-other-cloudwatch-action-is-allowed' do
      problems = environments.flat_map do |env|
        policy = real(SloIamCheck.cd_file(env))
        SloIamCheck.other_cloudwatch(policy, env) + SloIamCheck.cloudwatch_alarms(policy, env).grep(/has a /) +
          SloIamCheck.describe_alarms(policy, env).grep(/has a /) + SloIamCheck.dashboard(policy, env).grep(/has a /)
      end

      expect(problems).to eq([])
    end
  end

  it 'has exactly one statement, Allow cloudwatch:GetMetricData on *, equal to the live policy',
     requirement: 'the-report-role-has-read-only-permissions',
     scenario: 'the-permissions-policy-is-exact' do
    policy = real(SloIamCheck::REPORT_FILE)

    expect(policy['Version']).to eq('2012-10-17')
    expect(SloIamCheck.permissions(policy)).to eq([])
    expect(policy).to eq(SloIamCheck.live_report_policy)
  end

  it 'gives the report role exactly the immutable main-branch subject and the live OIDC provider',
     requirement: 'the-report-role-trusts-only-this-repository-s-main-branch',
     scenario: 'the-trust-policy-is-exact' do
    values = tfvars

    expect(SloIamCheck.subjects(values['slo_report_subjects'])).to eq([])
    expect(values['slo_report_subjects']).to eq([SloIamCheck.live_report_subject])
    expect(values['oidc_provider_arn']).to eq(SloIamCheck::PROVIDER)
  end

  it 'rejects the old repository subject, naming the subject found and the one expected',
     requirement: 'the-report-role-trusts-only-this-repository-s-main-branch',
     scenario: 'the-old-repository-subject-is-rejected' do
    expect(SloIamCheck.subjects([SloIamCheck::OLD_SUBJECT]))
      .to include(a_string_including(SloIamCheck::OLD_SUBJECT, SloIamCheck::SUBJECT))
    expect(Array(tfvars['slo_report_subjects'])).not_to include(SloIamCheck::OLD_SUBJECT)
  end

  describe 'the failure path, on copies of the expected content' do
    it 'finds no problem in the expected content itself' do
      expect(SloIamCheck.permissions(SloIamCheck.golden_report_policy)).to eq([])
      expect(SloIamCheck.subjects([SloIamCheck::SUBJECT])).to eq([])
      environments.each do |env|
        golden = SloIamCheck.golden_cd_policy(env)
        expect(SloIamCheck.cloudwatch_alarms(golden, env)).to eq([])
        expect(SloIamCheck.describe_alarms(golden, env)).to eq([])
        expect(SloIamCheck.dashboard(golden, env)).to eq([])
        expect(SloIamCheck.other_cloudwatch(golden, env)).to eq([])
      end
    end

    it 'accepts only cloudwatch:TagResource in TagOwnResources, naming the file, the Sid and the action otherwise' do
      environments.each do |env|
        file = SloIamCheck.cd_file(env)
        tagging = lambda do |sid, actions|
          policy = copy(SloIamCheck.golden_cd_policy(env))
          policy['Statement'] << { 'Sid' => sid, 'Effect' => 'Allow', 'Action' => actions, 'Resource' => ['*'] }
          SloIamCheck.other_cloudwatch(policy, env)
        end

        expect(tagging.call('TagOwnResources', %w[cloudwatch:TagResource lambda:TagResource])).to eq([])
        expect(tagging.call('TagOwnResources', %w[cloudwatch:TagResource cloudwatch:PutMetricAlarm]))
          .to contain_exactly(a_string_including(file, 'TagOwnResources', 'cloudwatch:PutMetricAlarm'))
        expect(tagging.call('LambdaRead', %w[cloudwatch:TagResource]))
          .to contain_exactly(a_string_including(file, 'LambdaRead', 'cloudwatch:TagResource'))
      end
    end

    it 'fails for an extra action, naming the file and the action',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'an-extra-action-fails' do
      report = copy(SloIamCheck.golden_report_policy)
      report['Statement'].first['Action'] << 'cloudwatch:GetMetricStatistics'
      expect(SloIamCheck.permissions(report))
        .to include(a_string_including('slo-report.json', 'cloudwatch:GetMetricStatistics'))

      environments.each do |env|
        cd = copy(SloIamCheck.golden_cd_policy(env))
        SloIamCheck.statement(cd, 'CloudWatchSloDashboard')['Action'] << 'cloudwatch:PutDashboard'
        expect(SloIamCheck.dashboard(cd, env))
          .to include(a_string_including("cd-deploy-#{env}.json", 'cloudwatch:PutDashboard'))
      end
    end

    it 'fails for an extra resource, naming the statement and the resource',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'an-extra-resource-fails' do
      environments.each do |env|
        other = (environments - [env]).first
        [
          'arn:aws:cloudwatch::757721680185:dashboard/*', SloIamCheck.dashboard_arn(other)
        ].each do |extra|
          cd = copy(SloIamCheck.golden_cd_policy(env))
          SloIamCheck.statement(cd, 'CloudWatchSloDashboard')['Resource'] << extra
          expect(SloIamCheck.dashboard(cd, env)).to include(a_string_including('CloudWatchSloDashboard', extra))
        end
      end
    end

    it 'fails for a second statement, naming the file',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'an-extra-statement-fails' do
      report = copy(SloIamCheck.golden_report_policy)
      report['Statement'] << { 'Effect' => 'Allow', 'Action' => ['cloudwatch:ListMetrics'], 'Resource' => '*' }

      expect(SloIamCheck.permissions(report)).to include(a_string_including('slo-report.json', '2 statements'))
    end

    it 'fails for a second subject or a wildcard subject, naming the subject',
       requirement: 'an-extra-grant-in-any-of-these-policies-fails-rspec',
       scenario: 'a-looser-trust-condition-fails' do
      second = 'repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/other'
      wildcard = 'repo:greeterhq/greeter-http:*'

      expect(SloIamCheck.subjects([SloIamCheck::SUBJECT, second])).to include(a_string_including(second))
      expect(SloIamCheck.subjects([wildcard])).to include(a_string_including(wildcard))
    end
  end
end
