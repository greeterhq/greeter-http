# frozen_string_literal: true

require 'spec_helper'
require 'json'

# Red tests for rename-dev-to-stage, security findings S2, S8 and S9 (see the
# change's design.md). trust.json is the trust policy of the CD role
# greeter-http-cd-deploy. It must trust exactly the GitHub environments stage
# and prod of this repository, by the immutable subject GitHub sends
# (use_immutable_subject: true), matched with StringEquals so that a wildcard
# can never widen it. These are security checks, not OpenSpec scenarios, so the
# examples carry no requirement: tag.
RSpec.describe 'CD role trust policy (trust.json)' do
  CD_TRUST_PROVIDER = 'arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com'
  CD_TRUST_AUD = 'token.actions.githubusercontent.com:aud'
  CD_TRUST_SUB = 'token.actions.githubusercontent.com:sub'
  CD_TRUST_SUBJECTS = %w[
    repo:greeterhq@343557488/greeter-http@1411751625:environment:stage
    repo:greeterhq@343557488/greeter-http@1411751625:environment:prod
  ].freeze
  CD_TRUST_PLAIN_SUBJECTS = %w[
    repo:greeterhq/greeter-http:environment:stage
    repo:greeterhq/greeter-http:environment:prod
  ].freeze

  let(:policy) { JSON.parse(File.read(File.expand_path('../../trust.json', __dir__))) }
  let(:expected) do
    { 'Version' => '2012-10-17',
      'Statement' => [{ 'Effect' => 'Allow',
                        'Principal' => { 'Federated' => CD_TRUST_PROVIDER },
                        'Action' => 'sts:AssumeRoleWithWebIdentity',
                        'Condition' => { 'StringEquals' => { CD_TRUST_AUD => 'sts.amazonaws.com',
                                                             CD_TRUST_SUB => CD_TRUST_SUBJECTS } } }] }
  end

  # Every way the policy differs from the expected one, as messages naming the
  # value found and the value expected. Empty when the policy is exact.
  def problems(policy)
    statements = Array(policy['Statement'])
    return ["trust.json has #{statements.size} statements, expected 1"] unless statements.size == 1

    statement_problems(statements.first) + condition_problems(statements.first['Condition'] || {})
  end

  def statement_problems(statement)
    {
      'Effect' => 'Allow',
      'Principal' => { 'Federated' => CD_TRUST_PROVIDER },
      'Action' => 'sts:AssumeRoleWithWebIdentity'
    }.filter_map do |key, value|
      "#{key} is #{statement[key].inspect}, expected #{value.inspect}" unless statement[key] == value
    end
  end

  def condition_problems(condition)
    found = []
    found << "condition operators are #{condition.keys.inspect}, expected [\"StringEquals\"]" unless
      condition.keys == ['StringEquals']
    equals = condition['StringEquals'] || {}
    keys = [CD_TRUST_AUD, CD_TRUST_SUB].sort
    unless equals.keys.sort == keys
      found << "StringEquals keys are #{equals.keys.sort.inspect}, expected #{keys.inspect}"
    end
    found << "aud is #{equals[CD_TRUST_AUD].inspect}, expected \"sts.amazonaws.com\"" unless
      equals[CD_TRUST_AUD] == 'sts.amazonaws.com'
    found << "sub is #{equals[CD_TRUST_SUB].inspect}, expected #{CD_TRUST_SUBJECTS.inspect}" unless
      equals[CD_TRUST_SUB] == CD_TRUST_SUBJECTS
    found
  end

  it 'trusts exactly the stage and prod environments by their immutable subjects, with StringEquals' do
    expect(policy['Version']).to eq('2012-10-17')
    expect(problems(policy)).to eq([])
  end

  it 'has no wildcard in any subject' do
    conditions = Array(policy['Statement']).flat_map { |s| (s['Condition'] || {}).values }
    subjects = conditions.flat_map { |operator| Array(operator[CD_TRUST_SUB]) }

    expect(subjects.grep(/[*?]/)).to eq([])
  end

  it 'accepts the expected policy, so the check itself is exact' do
    expect(problems(expected)).to eq([])
  end

  it 'rejects the plain repo:greeterhq/greeter-http subjects, naming the subject found and the one expected' do
    plain = Marshal.load(Marshal.dump(expected))
    plain['Statement'].first['Condition']['StringEquals'][CD_TRUST_SUB] = CD_TRUST_PLAIN_SUBJECTS

    found = problems(plain)

    expect(found.size).to eq(1)
    expect(found.first).to include(CD_TRUST_PLAIN_SUBJECTS.first, CD_TRUST_SUBJECTS.first)
  end
end
