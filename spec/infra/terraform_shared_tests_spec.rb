# frozen_string_literal: true

require 'spec_helper'
require 'open3'

# Red tests for the adopt-shared-roles change (capability: shared-iam-roles).
#
# The trace check reads RSpec and Cucumber tags only, so each Terraform test
# file of infra/terraform/shared is traced through one example here (design.md
# D6). Each example runs its file under the mock provider with shared.tfvars.
# They need Terraform and a network connection to GitHub and the Terraform
# registry (module and provider downloads), never AWS, so they carry
# `terraform: true` and run only when GREETER_TERRAFORM_TESTS=1.
RSpec.describe 'Terraform tests of infra/terraform/shared', :terraform do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:tf_root) { File.join(repo_root, 'infra', 'terraform', 'shared') }

  # No AWS credentials reach Terraform, even if the caller has some.
  let(:env) do
    { 'AWS_ACCESS_KEY_ID' => nil, 'AWS_SECRET_ACCESS_KEY' => nil, 'AWS_SESSION_TOKEN' => nil,
      'AWS_PROFILE' => nil, 'AWS_CONFIG_FILE' => File::NULL, 'AWS_SHARED_CREDENTIALS_FILE' => File::NULL,
      'AWS_EC2_METADATA_DISABLED' => 'true', 'TF_IN_AUTOMATION' => '1',
      'TF_DATA_DIR' => File.join(repo_root, 'tmp', 'tf-check', 'shared') }
  end

  def terraform(*args)
    Open3.capture2e(env, 'terraform', "-chdir=#{tf_root}", *args)
  end

  # Runs one test file with shared.tfvars and returns its output when it fails
  # (empty when it passes). init runs first each time.
  def failures(name)
    expect(Dir[File.join(tf_root, '*.tf')]).not_to be_empty, "no .tf files in #{tf_root}"
    path = File.join(tf_root, 'tests', "#{name}.tftest.hcl")
    expect(File.exist?(path)).to be(true), "#{path} is missing"
    output, status = terraform('init', '-backend=false', '-lockfile=readonly', '-input=false', '-no-color')
    return { 'init' => output } unless status.success?

    output, status = terraform('test', '-var-file=shared.tfvars', "-filter=tests/#{name}.tftest.hcl", '-no-color')
    status.success? ? {} : { 'test' => output }
  end

  it 'gives the four roles their decided settings and trust',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'role-settings-and-trust-match-the-decided-roles' do
    expect(failures('role-settings-and-trust-match-the-decided-roles')).to eq({})
  end

  describe 'the CD policy validations' do
    it 'plans both CD policies, whose Resource "*" statements hold only T4 actions',
       requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
       scenario: 'resource-star-is-limited-to-unscopable-actions-t4' do
      expect(failures('resource-star-is-limited-to-unscopable-actions-t4')).to eq({})
    end

    it 'fails the plan for a scopable action on Resource "*"',
       requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
       scenario: 'a-scopable-action-on-resource-star-fails-the-plan-t4' do
      expect(failures('a-scopable-action-on-resource-star-fails-the-plan-t4')).to eq({})
    end

    it 'plans both CD policies, each passing only its own function role to Lambda',
       requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
       scenario: 'passrole-is-limited-to-its-own-function-role-t5' do
      expect(failures('passrole-is-limited-to-its-own-function-role-t5')).to eq({})
    end

    it 'fails the plan for a broad, foreign or unconditioned PassRole',
       requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
       scenario: 'a-broad-or-unconditioned-passrole-fails-the-plan-t5' do
      expect(failures('a-broad-or-unconditioned-passrole-fails-the-plan-t5')).to eq({})
    end
  end

  # detect-drift design.md D1, D2.
  describe 'the drift policy validations' do
    # A plan-time check of the real drift.json. Its scenario, "The drift policy
    # holds no write", is traced by spec/infra/drift_policy_spec.rb, so this
    # example carries no requirement: tag.
    it 'plans the drift policy, which holds only reads and no lock file or shared state' do
      expect(failures('the-drift-policy-is-read-only')).to eq({})
    end

    it 'fails the plan for a write in the drift policy',
       requirement: 'the-drift-role-can-only-read-both-environments-resources-and-service-state',
       scenario: 'a-write-in-the-drift-policy-fails-the-plan' do
      expect(failures('a-write-in-the-drift-policy-fails-the-plan')).to eq({})
    end
  end

  # plan-on-pull-request design.md D1.
  describe 'the plan role' do
    it 'gives the plan role its decided settings and the pull_request subject',
       requirement: 'the-plan-role-reads-like-the-drift-role-and-trusts-only-pull-requests-of-this-repository',
       scenario: 'the-plan-role-has-the-decided-settings-and-subject' do
      expect(failures('the-plan-role-has-the-decided-settings-and-subject')).to eq({})
    end

    it 'lets only the plan role trust a pull_request subject',
       requirement: 'the-plan-role-reads-like-the-drift-role-and-trusts-only-pull-requests-of-this-repository',
       scenario: 'only-the-plan-role-trusts-a-pull-request-subject' do
      expect(failures('only-the-plan-role-trusts-a-pull-request-subject')).to eq({})
    end
  end
end
