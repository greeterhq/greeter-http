# frozen_string_literal: true

require 'spec_helper'
require 'uri'
require_relative '../support/cd_deploy_policy_check'

# Red tests for the adopt-shared-roles change (capability: shared-iam-roles).
#
# Reads infra/terraform/shared/policies/cd-deploy-prod.json with
# infra/terraform/inventory/greeter-http-prod.json, and cd-deploy-stage.json
# with greeter-http-stage.json (design.md D4). Each example checks both
# policies and lists every problem it finds.
RSpec.describe 'CD Terraform deploy policies' do
  def problems(check)
    CdDeployPolicyCheck::ENVIRONMENTS.flat_map { |environment| CdDeployPolicyCheck.public_send(check, environment) }
  end

  it 'lets each CD role read every resource of its own environment and name no other',
     requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
     scenario: 'every-root-resource-can-be-read' do
    expect(problems(:reads)).to eq([])
  end

  it 'limits Lambda updates to its own function and the other writes to PassRole, state and KMS through Lambda',
     requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
     scenario: 'lambda-updates-are-limited-to-its-own-function' do
    expect(problems(:lambda_updates)).to eq([])
  end

  it 'limits state access to its own state object and lock file',
     requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
     scenario: 'state-access-is-limited-to-the-service-state' do
    expect(problems(:state)).to eq([])
  end

  it 'allows no delete, create or wildcard action',
     requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
     scenario: 'no-delete-create-or-wildcard-action-is-allowed' do
    expect(problems(:no_delete_create_or_wildcard)).to eq([])
  end

  # canary-role-policy-permission (design.md D1, D6): the one statement that lets
  # a CD role write its own canary role's inline policy.
  it 'lets each CD role write the inline policy of its own canary role only, and no other IAM write',
     requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
     scenario: 'role-policy-writes-are-limited-to-its-own-canary-role' do
    expect(problems(:canary_role_policy)).to eq([])
  end

  # tag-permissions (design.md D1 to D4, D7): the tag statements.
  it 'gives each CD role exactly the three tag statements on its own environment\'s resources',
     requirement: 'each-cd-role-can-tag-only-its-own-environment-s-resources-with-service-and-environment',
     scenario: 'every-taggable-resource-of-the-environment-can-be-tagged' do
    expect(problems(:tag_scope)).to eq([])
  end

  it 'limits every tag write to the two tag keys, with both conditions',
     requirement: 'each-cd-role-can-tag-only-its-own-environment-s-resources-with-service-and-environment',
     scenario: 'tag-writes-are-limited-to-the-two-tag-keys' do
    expect(problems(:tag_conditions)).to eq([])
  end

  it 'allows no untag action, no s3:PutBucketTagging and no apigateway: action but GET, PATCH and POST',
     requirement: 'each-cd-role-can-tag-only-its-own-environment-s-resources-with-service-and-environment',
     scenario: 'no-untag-action-and-no-s3-putbuckettagging' do
    expect(problems(:untag)).to eq([])
  end

  it 'keeps each policy under 10,240 characters without whitespace',
     requirement: 'each-cd-role-can-tag-only-its-own-environment-s-resources-with-service-and-environment',
     scenario: 'each-policy-stays-under-the-iam-size-limit' do
    expect(problems(:size)).to eq([])
  end

  # Each example changes one thing in a copy of the expected tag statements and
  # expects the check to name the file, the Sid and the wrong item. They run on
  # copies, so they pass as soon as the check exists: they show that the check
  # fails, they are not the red tests.
  describe 'the failure path, on copies of the expected content' do
    let(:check) { CdDeployPolicyCheck }

    def copy(object)
      Marshal.load(Marshal.dump(object))
    end

    def file(environment) = CdDeployPolicyCheck.file(environment)

    # The expected policy: the three tag statements, built from the check's
    # constants and the inventories (through CdDeployPolicyCheck.resources).
    def expected_policy(environment)
      statements = CdDeployPolicyCheck.expected_tag_statements(environment).map do |sid, expected|
        { 'Sid' => sid, 'Effect' => 'Allow' }.merge(copy(expected))
                                             .merge('Condition' => copy(CdDeployPolicyCheck::TAG_CONDITION))
      end
      copy('Version' => '2012-10-17', 'Statement' => statements)
    end

    # Yields a fresh copy of each environment's expected policy, and each tag
    # statement of it.
    def each_tag_statement
      CdDeployPolicyCheck::ENVIRONMENTS.each do |environment|
        CdDeployPolicyCheck::TAG_SIDS.each do |sid|
          policy = expected_policy(environment)
          yield environment, sid, policy, policy['Statement'].find { |statement| statement['Sid'] == sid }
        end
      end
    end

    def each_policy
      CdDeployPolicyCheck::ENVIRONMENTS.each { |environment| yield environment, expected_policy(environment) }
    end

    it 'finds no problem in the expected content itself' do
      each_policy do |environment, policy|
        expect(check.tag_scope(environment, policy)).to eq([])
        expect(check.tag_conditions(environment, policy)).to eq([])
        expect(check.untag(environment, policy)).to eq([])
        expect(check.size(environment, "#{'x' * 10_239} \n\t")).to eq([])
      end
    end

    it 'accepts the two tag keys in any order' do
      each_tag_statement do |environment, _sid, policy, statement|
        statement['Condition']['ForAllValues:StringEquals']['aws:TagKeys'].reverse!

        expect(check.tag_conditions(environment, policy)).to eq([])
      end
    end

    it 'fails for a missing resource, naming the file, the Sid and the resource' do
      each_tag_statement do |environment, sid, policy, statement|
        removed = statement['Resource'].shift

        expect(check.tag_scope(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'lacks the resource', removed))
      end
    end

    it 'fails for an extra or a repeated action, naming the file, the Sid and the action' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Action'] << 'lambda:UpdateFunctionCode' << statement['Action'].first

        expect(check.tag_scope(environment, policy)).to contain_exactly(
          a_string_including(file(environment), sid, 'extra action', 'lambda:UpdateFunctionCode'),
          a_string_including(file(environment), sid, 'repeats the action', statement['Action'].first)
        )
      end
    end

    it 'fails for a statement that occurs twice, naming the file and the Sid' do
      each_tag_statement do |environment, sid, policy, statement|
        policy['Statement'] << copy(statement)

        expect(check.tag_scope(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'occurs 2 times'))
      end
    end

    it 'fails for an Effect other than Allow, naming the file, the Sid and the Effect' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Effect'] = 'Deny'

        expect(check.tag_scope(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, '"Deny"'))
      end
    end

    it 'reports a missing statement without raising, in tag_scope and tag_conditions' do
      each_tag_statement do |environment, sid, policy, statement|
        policy['Statement'].delete(statement)
        message = a_string_including(file(environment), sid, 'is missing')

        expect(check.tag_scope(environment, policy)).to contain_exactly(message)
        expect(check.tag_conditions(environment, policy)).to contain_exactly(message)
      end
      CdDeployPolicyCheck::ENVIRONMENTS.each do |environment|
        expect(check.tag_scope(environment, {}).size).to eq(3)
        expect(check.tag_conditions(environment, {}).size).to eq(3)
        expect(check.untag(environment, {})).to eq([])
      end
    end

    it 'fails for a text of 10,240 characters, naming the file and the count' do
      CdDeployPolicyCheck::ENVIRONMENTS.each do |environment|
        expect(check.size(environment, 'x' * 10_240))
          .to contain_exactly(a_string_including(file(environment), '10240'))
      end
    end

    it 'fails for a resource of the other environment, naming the file, the Sid and the ARN' do
      each_tag_statement do |environment, sid, policy, statement|
        other = (CdDeployPolicyCheck::ENVIRONMENTS - [environment]).first
        foreign = check.expected_tag_statements(other).fetch(sid).fetch('Resource').first
        statement['Resource'] << foreign

        expect(check.tag_scope(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, foreign, "resource of the #{other}"))
      end
    end

    it 'fails for a /tags/ ARN in URL-encoded form, naming the file, TagApi and the ARN' do
      CdDeployPolicyCheck::ENVIRONMENTS.each do |environment|
        policy = expected_policy(environment)
        statement = policy['Statement'].find { |s| s['Sid'] == 'TagApi' }
        plain = statement['Resource'].last
        encoded = "arn:aws:apigateway:eu-west-2::/tags/#{URI.encode_www_form_component(check.stage_arn(environment))}"
        statement['Resource'][-1] = encoded

        expect(plain).to eq(check.tags_arn(check.stage_arn(environment)))
        expect(check.tag_scope(environment, policy)).to include(
          a_string_including(file(environment), 'TagApi', encoded, 'URL-encoded'),
          a_string_including(file(environment), 'TagApi', 'lacks the resource', plain)
        )
      end
    end

    it 'fails for a wildcard resource, naming the file and the Sid' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Resource'] << '*'

        expect(check.tag_scope(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'extra resource *', 'wildcard'))
      end
    end

    it 'fails when the ForAllValues condition is missing, naming the file, the Sid and the condition' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Condition'].delete('ForAllValues:StringEquals')

        expect(check.tag_conditions(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid,
'lacks the condition ForAllValues:StringEquals'))
      end
    end

    it 'fails when the Null condition is missing, naming the file, the Sid and the condition' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Condition'].delete('Null')

        expect(check.tag_conditions(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'lacks the condition Null'))
      end
    end

    it 'fails when Null is anything but the string "false"' do
      [false, 'False', true, 'true', ['false']].each do |wrong|
        each_tag_statement do |environment, sid, policy, statement|
          statement['Condition']['Null']['aws:TagKeys'] = wrong

          expect(check.tag_conditions(environment, policy))
            .to contain_exactly(a_string_including(file(environment), sid, 'Null aws:TagKeys', wrong.inspect))
        end
      end
    end

    it 'fails for a third tag key, naming the file, the Sid and the key' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Condition']['ForAllValues:StringEquals']['aws:TagKeys'] << 'Owner'

        expect(check.tag_conditions(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'extra tag key Owner'))
      end
    end

    it 'fails for a missing tag key, a repeated tag key and another condition, naming the Sid' do
      each_tag_statement do |environment, sid, policy, statement|
        condition = statement['Condition']
        condition['ForAllValues:StringEquals']['aws:TagKeys'] = %w[Service Service]
        condition['StringEquals'] = { 'aws:RequestTag/Service' => 'greeter-http' }

        expect(check.tag_conditions(environment, policy)).to contain_exactly(
          a_string_including(file(environment), sid, 'lacks the tag key Environment'),
          a_string_including(file(environment), sid, 'repeats the tag key Service'),
          a_string_including(file(environment), sid, 'extra condition StringEquals')
        )
      end
    end

    it 'fails for another statement that allows a tag action, PATCH or POST on any resource' do
      %w[lambda:TagResource apigateway:PATCH apigateway:POST lambda:*].each do |action|
        each_policy do |environment, policy|
          policy['Statement'] << { 'Sid' => 'Other', 'Effect' => 'Allow', 'Action' => [action], 'Resource' => '*' }

          expect(check.tag_conditions(environment, policy))
            .to contain_exactly(a_string_including(file(environment), 'Other', action))
        end
      end
    end

    it 'fails for an untag action, naming the file, the Sid and the action' do
      %w[lambda:UntagResource iam:UntagRole logs:UntagResource].each do |action|
        each_tag_statement do |environment, sid, policy, statement|
          statement['Action'] << action

          expect(check.untag(environment, policy))
            .to contain_exactly(a_string_including(file(environment), sid, action, 'untag'))
        end
      end
    end

    it 'fails for s3:PutBucketTagging, naming the file, the Sid and the action' do
      each_tag_statement do |environment, sid, policy, statement|
        statement['Action'] << 's3:PutBucketTagging'

        expect(check.untag(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 's3:PutBucketTagging'))
      end
    end

    it 'fails for an apigateway: action other than GET, PATCH and POST, naming the file and the action' do
      %w[apigateway:DELETE apigateway:PUT apigateway:*].each do |action|
        each_policy do |environment, policy|
          policy['Statement'].first['Action'] << action

          expect(check.untag(environment, policy))
            .to contain_exactly(a_string_including(file(environment), action))
        end
      end
    end
  end

  # Each example changes one thing in a fresh copy of the expected policy and
  # expects exactly one message that names the file, the Sid and the wrong item.
  # They run on copies, so they pass as soon as the check exists: they show that
  # the check fails, they are not the red test.
  describe 'the failure path of the canary role policy statement, on copies of the expected content' do
    let(:check) { CdDeployPolicyCheck }
    let(:sid) { CdDeployPolicyCheck::CANARY_SID }

    def file(environment) = CdDeployPolicyCheck.file(environment)
    def other(environment) = CdDeployPolicyCheck.other(environment)
    def function_role(environment) = CdDeployPolicyCheck.inventory(environment).fetch('function').fetch('Role')

    # A fresh policy on each call: the statement of the design, and the other
    # IAM statements a CD policy has (reads, PassRole and TagRole), which the
    # check must accept.
    def expected_policy(environment)
      tag_own = CdDeployPolicyCheck.expected_tag_statements(environment).fetch('TagOwnResources')
      Marshal.load(Marshal.dump(
                     'Version' => '2012-10-17',
                     'Statement' => [
                       { 'Sid' => 'IamRead', 'Effect' => 'Allow',
                         'Action' => CdDeployPolicyCheck::READS.fetch(:role),
                         'Resource' => CdDeployPolicyCheck.resources(environment).fetch(:role) },
                       CdDeployPolicyCheck.expected_canary_statement(environment),
                       { 'Sid' => 'PassFunctionRole', 'Effect' => 'Allow', 'Action' => ['iam:PassRole'],
                         'Resource' => [function_role(environment)],
                         'Condition' => { 'StringEquals' => { 'iam:PassedToService' => 'lambda.amazonaws.com' } } },
                       { 'Sid' => 'TagOwnResources', 'Effect' => 'Allow' }.merge(tag_own)
                     ]
                   ))
    end

    def each_policy
      CdDeployPolicyCheck::ENVIRONMENTS.each { |environment| yield environment, expected_policy(environment) }
    end

    # Yields a fresh copy and the statement PutCanaryRolePolicy of it.
    def each_canary_statement
      each_policy do |environment, policy|
        yield environment, policy, policy['Statement'].find { |statement| statement['Sid'] == sid }
      end
    end

    def other_statement(action, environment)
      { 'Sid' => 'Other', 'Effect' => 'Allow', 'Action' => [action], 'Resource' => [function_role(environment)] }
    end

    it 'finds no problem in the expected content itself, which holds iam:PassRole, iam:TagRole and the IAM reads' do
      each_policy do |environment, policy|
        expect(check.canary_role_policy(environment, policy)).to eq([])
      end
    end

    it 'reports a missing statement without raising, for a policy without it, for {} and for no policy' do
      each_canary_statement do |environment, policy, statement|
        policy['Statement'].delete(statement)

        expect(check.canary_role_policy(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'is missing'))
        expect(check.canary_role_policy(environment, {}))
          .to contain_exactly(a_string_including(file(environment), sid, 'is missing'))
        expect(check.canary_role_policy(environment, nil))
          .to contain_exactly(a_string_including(file(environment), 'is missing'))
      end
    end

    it 'fails for a statement that occurs twice, naming the file and the Sid' do
      each_canary_statement do |environment, policy, statement|
        policy['Statement'] << Marshal.load(Marshal.dump(statement))

        expect(check.canary_role_policy(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'occurs 2 times'))
      end
    end

    it 'fails for an Effect other than Allow, naming the file, the Sid and the Effect' do
      each_canary_statement do |environment, policy, statement|
        statement['Effect'] = 'Deny'

        expect(check.canary_role_policy(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, '"Deny"'))
      end
    end

    it 'fails when the function role is added to Resource, naming the file, the Sid and the ARN' do
      each_canary_statement do |environment, policy, statement|
        statement['Resource'] << function_role(environment)

        expect(check.canary_role_policy(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'extra resource', function_role(environment)))
      end
    end

    it 'fails when the other environment\'s canary role is added to Resource, naming the file, the Sid and the ARN' do
      each_canary_statement do |environment, policy, statement|
        foreign = check.expected_canary_statement(other(environment)).fetch('Resource').first
        statement['Resource'] << foreign

        expect(check.canary_role_policy(environment, policy)).to contain_exactly(
          a_string_including(file(environment), sid, 'extra resource', foreign,
                             "resource of the #{other(environment)} environment")
        )
      end
    end

    it 'fails when Resource "*" is added, naming the file and the Sid' do
      each_canary_statement do |environment, policy, statement|
        statement['Resource'] << '*'

        expect(check.canary_role_policy(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'extra resource *', 'wildcard'))
      end
    end

    it 'fails for an extra action in the statement, naming the file, the Sid and the action' do
      each_canary_statement do |environment, policy, statement|
        statement['Action'] << 'iam:AttachRolePolicy'

        expect(check.canary_role_policy(environment, policy))
          .to contain_exactly(a_string_including(file(environment), sid, 'extra action', 'iam:AttachRolePolicy'))
      end
    end

    it 'fails for any Condition, also an empty one, naming the file and the Sid' do
      [{ 'StringEquals' => { 'iam:PolicyARN' => 'arn:aws:iam::aws:policy/ReadOnlyAccess' } }, {}].each do |condition|
        each_canary_statement do |environment, policy, statement|
          statement['Condition'] = condition

          expect(check.canary_role_policy(environment, policy))
            .to contain_exactly(a_string_including(file(environment), sid, 'Condition', 'expected none'))
        end
      end
    end

    it 'fails once for iam:PutRolePolicy, iam:Put* and iam:* in another statement, naming the Sid and the action' do
      %w[iam:PutRolePolicy iam:Put* iam:*].each do |action|
        each_policy do |environment, policy|
          policy['Statement'] << other_statement(action, environment)

          expect(check.canary_role_policy(environment, policy))
            .to contain_exactly(a_string_including(file(environment), 'Other', action, 'only PutCanaryRolePolicy may'))
        end
      end
    end

    it 'fails for another IAM write in another statement, naming the file, the Sid and the action' do
      %w[iam:AttachRolePolicy iam:UpdateAssumeRolePolicy iam:DeleteRolePolicy].each do |action|
        each_policy do |environment, policy|
          policy['Statement'] << other_statement(action, environment)

          expect(check.canary_role_policy(environment, policy))
            .to contain_exactly(a_string_including(file(environment), 'Other', 'IAM write', action))
        end
      end
    end
  end
end
