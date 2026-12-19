# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/drift_policy_check'

# Red tests for the detect-drift change (capability: shared-iam-roles).
#
# Reads infra/terraform/shared/policies/drift.json with both environments'
# inventories (design.md D2). The expected reads come from
# CdDeployPolicyCheck, so the drift role reads exactly what a CD plan reads, in
# both environments. "A write in the drift policy fails the plan" is a
# Terraform test, traced in spec/infra/terraform_shared_tests_spec.rb, and "The
# drift role's ARN is an output" is in spec/infra/terraform_shared_root_spec.rb.
RSpec.describe 'Drift role policy' do
  it 'reads every resource of both environments with the CD read actions, and names no other',
     requirement: 'the-drift-role-can-only-read-both-environments-resources-and-service-state',
     scenario: 'every-resource-of-both-environments-can-be-read' do
    expect(DriftPolicyCheck.reads).to eq([])
  end

  it 'has exactly the decided statements, and the CD policies\' CloudWatchDescribeAlarms',
     requirement: 'the-drift-role-can-only-read-both-environments-resources-and-service-state',
     scenario: 'the-drift-policy-has-exactly-the-decided-statements' do
    expect(DriftPolicyCheck.statements_exact).to eq([])
  end

  it 'reads only the two service state objects, with no lock file and no shared state',
     requirement: 'the-drift-role-can-only-read-both-environments-resources-and-service-state',
     scenario: 'state-access-is-read-only-and-limited-to-the-service-state' do
    expect(DriftPolicyCheck.state).to eq([])
  end

  it 'holds only reads, with kms:Decrypt only on both keys through Lambda',
     requirement: 'the-drift-role-can-only-read-both-environments-resources-and-service-state',
     scenario: 'the-drift-policy-holds-no-write' do
    expect(DriftPolicyCheck.no_write).to eq([])
  end
end
