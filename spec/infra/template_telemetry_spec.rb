# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# infra/template.yaml uses CloudFormation short tags (!Sub, !Ref, !GetAtt); the
# YAML loader keeps the plain scalar, so !GetAtt GreetingsTable.Arn reads as the
# string "GreetingsTable.Arn".
RSpec.describe 'telemetry infrastructure' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:template) { YAML.safe_load_file(File.join(root, 'infra/template.yaml'), aliases: true) }
  let(:function) { template.dig('Resources', 'GreeterFunction', 'Properties') }
  let(:policies) { function['Policies'] }

  let(:xray_actions) { %w[xray:PutTraceSegments xray:PutSpans xray:PutSpansForIndexing] }
  let(:existing_policy) do
    { 'Version' => '2012-10-17',
      'Statement' => [
        { 'Effect' => 'Allow',
          'Action' => %w[dynamodb:GetItem dynamodb:PutItem dynamodb:UpdateItem],
          'Resource' => 'GreetingsTable.Arn' },
        { 'Effect' => 'Allow', 'Action' => ['kms:Decrypt'], 'Resource' => 'EncryptionKey.Arn' }
      ] }
  end

  def xray_statements
    policies.grep(Hash).flat_map { |doc| doc['Statement'] }.select do |statement|
      Array(statement['Action']).any? { |action| action.start_with?('xray:') }
    end
  end

  describe 'the function' do
    it 'has the ADOT layer, the three environment variables and one exact X-Ray statement',
       requirement: 'the-function-role-gains-only-the-x-ray-write-statement',
       scenario: 'inline-statement-as-specified' do
      expect(function['Layers'].to_s)
        .to include('901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4')
      expect(function.dig('Environment', 'Variables')).to include(
        'OPENTELEMETRY_COLLECTOR_CONFIG_URI' => '/var/task/collector.yaml',
        'OTEL_SERVICE_NAME' => 'greeter-http',
        'OTEL_EXPORTER_OTLP_ENDPOINT' => 'http://localhost:4318'
      )
      expect(xray_statements.size).to eq(1)
      statement = xray_statements.first
      expect(statement['Effect']).to eq('Allow')
      expect(statement['Action']).to match_array(xray_actions)
      expect(statement['Resource']).to eq('*')
      expect(statement).not_to have_key('Condition')
    end

    it 'attaches no AWS managed policy',
       requirement: 'the-function-role-gains-only-the-x-ray-write-statement',
       scenario: 'no-managed-policy-attached' do
      expect(policies.grep(String)).to be_empty
      expect(policies.to_s).not_to include('CloudWatchLambdaApplicationSignals')
      expect(policies.to_s).not_to include('arn:aws:iam::aws:policy')
    end

    it 'adds nothing to the existing DynamoDB and KMS policy but the X-Ray statement',
       requirement: 'the-function-role-gains-only-the-x-ray-write-statement',
       scenario: 'function-role-gains-no-other-new-permission' do
      documents = policies.grep(Hash)
      expect(documents).to include(existing_policy)
      added = documents.reject { |doc| doc == existing_policy }
      expect(added.flat_map { |doc| doc['Statement'] }).to eq(xray_statements)
      expect(added.size).to eq(1)
      expect(policies.size).to eq(2)
    end
  end

  describe 'collector.yaml' do
    let(:collector_path) { File.join(root, 'collector.yaml') }

    it 'binds the OTLP receiver to localhost and exports to the regional X-Ray endpoint with SigV4',
       requirement: 'the-collector-listens-on-localhost-only', scenario: 'collector-configuration' do
      expect(File).to exist(collector_path)
      config = YAML.safe_load_file(collector_path)

      endpoints = config.fetch('receivers').values.flat_map do |receiver|
        receiver.fetch('protocols', {}).values.map { |protocol| protocol['endpoint'] }
      end
      expect(endpoints).to eq(['localhost:4318'])
      expect(endpoints.join).not_to include('0.0.0.0')
      exporter = config.dig('exporters', 'otlp_http')
      expect(exporter['traces_endpoint']).to eq('https://xray.${env:AWS_REGION}.amazonaws.com/v1/traces')
      expect(exporter.dig('auth', 'authenticator')).to eq('sigv4auth')
      expect(config.dig('service', 'pipelines', 'traces')).to eq('receivers' => ['otlp'], 'exporters' => ['otlp_http'])
    end
  end
end
