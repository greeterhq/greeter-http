# frozen_string_literal: true

require 'spec_helper'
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
end
