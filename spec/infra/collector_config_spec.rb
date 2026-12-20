# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# The collector.yaml check of the add-opentelemetry change (capability:
# request-telemetry), moved unchanged from spec/infra/template_telemetry_spec.rb
# by the retire-template-requirements change. The root's side of the same
# requirement is the Terraform test
# the-root-points-the-function-at-the-collector.tftest.hcl.
RSpec.describe 'telemetry infrastructure' do
  let(:root) { File.expand_path('../..', __dir__) }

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
