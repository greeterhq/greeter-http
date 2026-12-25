# frozen_string_literal: true

require 'spec_helper'
require 'open3'

# Red tests for the adopt-terraform change (capability: terraform-stack).
#
# The trace check reads RSpec and Cucumber tags only, so each Terraform test
# file is traced through one example here (design.md D5). Each example runs its
# file under the mock provider once per environment. They need Terraform and a
# network connection to GitHub and the Terraform registry (module and provider
# downloads), never AWS, so they carry `terraform: true` and run only when
# GREETER_TERRAFORM_TESTS=1 (see spec_helper.rb).
RSpec.describe 'Terraform tests of infra/terraform/greeter-http', :terraform do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:tf_root) { File.join(repo_root, 'infra', 'terraform', 'greeter-http') }

  # No AWS credentials reach Terraform, even if the caller has some.
  let(:env) do
    { 'AWS_ACCESS_KEY_ID' => nil, 'AWS_SECRET_ACCESS_KEY' => nil, 'AWS_SESSION_TOKEN' => nil,
      'AWS_PROFILE' => nil, 'AWS_CONFIG_FILE' => File::NULL, 'AWS_SHARED_CREDENTIALS_FILE' => File::NULL,
      'AWS_EC2_METADATA_DISABLED' => 'true', 'TF_IN_AUTOMATION' => '1',
      'TF_DATA_DIR' => File.join(repo_root, 'tmp', 'tf-check', 'greeter-http') }
  end

  def terraform(*args)
    Open3.capture2e(env, 'terraform', "-chdir=#{tf_root}", *args)
  end

  # Runs one test file for both environments and returns the output of each
  # environment that failed (empty when both pass). init runs first each time;
  # with the modules and providers cached it is quick.
  def failures(name)
    expect(Dir[File.join(tf_root, '*.tf')]).not_to be_empty, "no .tf files in #{tf_root}"
    path = File.join(tf_root, 'tests', "#{name}.tftest.hcl")
    expect(File.exist?(path)).to be(true), "#{path} is missing"
    output, status = terraform('init', '-backend=false', '-lockfile=readonly', '-input=false', '-no-color')
    return { 'init' => output } unless status.success?

    %w[stage prod].each_with_object({}) do |environment, failed|
      output, status = terraform('test', "-var-file=#{environment}.tfvars", "-filter=tests/#{name}.tftest.hcl",
                                 '-no-color')
      failed[environment] = output unless status.success?
    end
  end

  it 'plans each tfvars file as one environment',
     requirement: 'the-terraform-root-composes-the-four-modules-for-one-environment',
     scenario: 'each-tfvars-file-selects-one-environment' do
    expect(failures('each-tfvars-file-selects-one-environment')).to eq({})
  end

  it 'records the release tag and the root commit it applied, and rejects malformed values',
     requirement: 'cd-deploys-each-environment-by-applying-a-saved-plan',
     scenario: 'the-root-records-the-release-it-applied' do
    expect(failures('the-root-records-the-release-it-applied')).to eq({})
  end

  describe 'live values' do
    it 'uses the inventory physical names',
       requirement: 'every-module-input-reproduces-the-live-value',
       scenario: 'physical-names-match-the-inventory' do
      expect(failures('physical-names-match-the-inventory')).to eq({})
    end

    it 'uses the inventory function configuration',
       requirement: 'every-module-input-reproduces-the-live-value',
       scenario: 'function-configuration-matches-the-inventory' do
      expect(failures('function-configuration-matches-the-inventory')).to eq({})
    end

    it 'uses the inventory log, table and stage settings',
       requirement: 'every-module-input-reproduces-the-live-value',
       scenario: 'logs-table-and-api-stage-settings-match-the-inventory' do
      expect(failures('logs-table-and-api-stage-settings-match-the-inventory')).to eq({})
    end

    it 'uses the inventory tags',
       requirement: 'every-module-input-reproduces-the-live-value',
       scenario: 'tags-match-the-inventory' do
      expect(failures('tags-match-the-inventory')).to eq({})
    end

    it 'subscribes no alarm email',
       requirement: 'every-module-input-reproduces-the-live-value',
       scenario: 'no-alarm-email-is-subscribed' do
      expect(failures('no-alarm-email-is-subscribed')).to eq({})
    end
  end

  # Red test for the default-tags change: a mock provider shows no default_tags,
  # so the test reads the local the provider takes its tags from.
  describe 'default tags' do
    it 'sets exactly Service and Environment in local.default_tags, outside function_tags and api_tags',
       requirement: 'every-taggable-resource-carries-the-service-and-environment-tags',
       scenario: 'the-default-tags-are-service-and-environment' do
      expect(failures('the-default-tags-are-service-and-environment')).to eq({})
    end
  end

  # Red tests for the retire-template-requirements change: requirements once
  # checked against the SAM template, now checked against this root.
  describe 'requirements moved from the template' do
    it 'sets GREETER_STACK_NAME to the root stack name',
       requirement: 'the-root-tells-the-function-its-stack-name',
       scenario: 'the-root-sets-the-stack-name' do
      expect(failures('the-root-sets-the-stack-name')).to eq({})
    end

    it 'gives the function the ADOT layer and points it at collector.yaml and localhost:4318',
       requirement: 'the-collector-listens-on-localhost-only',
       scenario: 'the-root-points-the-function-at-the-collector' do
      expect(failures('the-root-points-the-function-at-the-collector')).to eq({})
    end

    it 'derives every SLO input it passes from docs/slos.yaml',
       requirement: 'the-root-s-slo-alarm-inputs-match-docs-slos-yaml',
       scenario: 'each-slo-input-is-derived-from-docs-slos-yaml' do
      expect(failures('each-slo-input-is-derived-from-docs-slos-yaml')).to eq({})
    end

    it 'passes only SLO inputs equal to the observability module defaults',
       requirement: 'the-root-s-slo-alarm-inputs-match-docs-slos-yaml',
       scenario: 'each-slo-input-equals-the-module-default' do
      expect(failures('each-slo-input-equals-the-module-default')).to eq({})
    end
  end

  # Hardening checks that verify no OpenSpec scenario, so they carry no
  # requirement tag (retire-template-requirements design.md D6 and Security
  # considerations S1).
  describe 'hardening' do
    it 'keeps the 5xx, p95 latency and canary backstop alarms (add-slos S1)' do
      expect(failures('backstop-alarms-stay-in-place')).to eq({})
    end

    it 'keeps exactly the two managed policies on the function role' do
      expect(failures('the-function-role-keeps-its-two-managed-policies')).to eq({})
    end
  end
end
