# frozen_string_literal: true

require 'spec_helper'
require 'json'

# Red test for rename-dev-stack-references, security findings T1 and T2 (see the
# change's design.md). The CD deploy policy may name exactly the stacks
# greeter-http-stage and greeter-http-prod: every resource that mentions
# greeter-http must be one of the patterns below, so a rename can neither leave
# greeter-http-dev behind nor widen a pattern (for example to role/greeter-http-*,
# which would let the role create and pass roles for any greeter-http prefix).
# This is a security check, not an OpenSpec scenario, so it carries no
# requirement: tag.
RSpec.describe 'CD deploy policy stack names (infra/cd-deploy-policy.json)' do
  CD_POLICY_GREETER_RESOURCES = %w[
    arn:aws:cloudformation:eu-west-2:757721680185:stack/greeter-http-stage/*
    arn:aws:cloudformation:eu-west-2:757721680185:stack/greeter-http-prod/*
    arn:aws:s3:::greeter-http-stage-*
    arn:aws:s3:::greeter-http-prod-*
    arn:aws:iam::757721680185:role/greeter-http-stage-*
    arn:aws:iam::757721680185:role/greeter-http-prod-*
    arn:aws:dynamodb:eu-west-2:757721680185:table/greeter-http-stage-*
    arn:aws:dynamodb:eu-west-2:757721680185:table/greeter-http-prod-*
    arn:aws:cloudwatch::757721680185:dashboard/greeter-http-stage-slo
    arn:aws:cloudwatch::757721680185:dashboard/greeter-http-prod-slo
    arn:aws:sns:eu-west-2:757721680185:greeter-http-*
  ].freeze

  let(:policy) { JSON.parse(File.read(File.expand_path('../../infra/cd-deploy-policy.json', __dir__))) }

  it 'names greeter-http only in the stage, prod and SNS resources' do
    found = Array(policy['Statement']).flat_map { |s| Array(s['Resource']) }.grep(/greeter-http/)

    aggregate_failures do
      expect(found - CD_POLICY_GREETER_RESOURCES).to eq([]), "extra resources: #{found - CD_POLICY_GREETER_RESOURCES}"
      expect(CD_POLICY_GREETER_RESOURCES - found).to eq([]), "missing resources: #{CD_POLICY_GREETER_RESOURCES - found}"
    end
  end
end
