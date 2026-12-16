# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the retain-stack-resources change (capability: stack-retention).
#
# Deleting greeter-http-stage or greeter-http-prod must delete no resource, so
# Terraform can import them. SAM copies DeletionPolicy and UpdateReplacePolicy
# from each AWS::Serverless::* resource to every resource it generates, except
# when a function sets DeploymentPreferences.
RSpec.describe 'stack retention in infra/template.yaml' do
  let(:template) { YAML.safe_load_file(File.expand_path('../../infra/template.yaml', __dir__), aliases: true) }
  let(:resources) { template.fetch('Resources') }

  # Logical names of the resources whose DeletionPolicy or UpdateReplacePolicy
  # is anything other than Retain (absent counts as not Retain).
  def missing_retention(resources)
    resources.reject do |_name, resource|
      resource['DeletionPolicy'] == 'Retain' && resource['UpdateReplacePolicy'] == 'Retain'
    end.keys.sort
  end

  it 'sets DeletionPolicy and UpdateReplacePolicy to Retain on every resource',
     requirement: 'every-template-resource-is-retained',
     scenario: 'every-resource-has-both-retain-attributes' do
    missing = missing_retention(resources)

    expect(resources).to include('PagingEmailSubscription')
    expect(missing).to be_empty, "missing Retain on #{missing.size} resources: #{missing.join(', ')}"
  end

  it 'reports by name each resource missing either attribute',
     requirement: 'every-template-resource-is-retained',
     scenario: 'a-resource-missing-either-attribute-is-reported-by-name' do
    sample = {
      'Retained' => { 'Type' => 'AWS::SNS::Topic', 'DeletionPolicy' => 'Retain', 'UpdateReplacePolicy' => 'Retain' },
      'NoDeletionPolicy' => { 'Type' => 'AWS::SNS::Topic', 'UpdateReplacePolicy' => 'Retain' },
      'NoUpdateReplacePolicy' => { 'Type' => 'AWS::SNS::Topic', 'DeletionPolicy' => 'Retain' }
    }

    expect(missing_retention(sample)).to eq(%w[NoDeletionPolicy NoUpdateReplacePolicy])
  end

  it 'retains every SAM resource so SAM copies the attributes to the resources it generates',
     requirement: 'every-template-resource-is-retained',
     scenario: 'generated-resources-inherit-the-attributes' do
    serverless = resources.select { |_name, resource| resource['Type'].start_with?('AWS::Serverless::') }
    with_deployment_preferences = serverless.select do |_name, resource|
      resource['Type'] == 'AWS::Serverless::Function' && resource.dig('Properties', 'DeploymentPreferences')
    end

    missing = missing_retention(serverless)
    preferring = with_deployment_preferences.keys

    expect(serverless).not_to be_empty
    expect(missing).to be_empty, "missing Retain on SAM resources: #{missing.join(', ')}"
    expect(preferring).to be_empty, "DeploymentPreferences set on: #{preferring.join(', ')}"
  end
end
