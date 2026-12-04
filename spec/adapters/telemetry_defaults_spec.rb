# frozen_string_literal: true

require 'spec_helper'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# RackApp and LambdaHandler default to InMemoryTelemetry.new and never check
# the telemetry for nil. The default is read through the public #telemetry
# readers.
RSpec.describe 'telemetry defaults of RackApp and LambdaHandler' do
  let(:adapters_dir) { File.expand_path('../../lib/greeter_http/adapters', __dir__) }

  it 'default to an InMemoryTelemetry instance and make no nil check on it',
     requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
     scenario: 'adapters-default-to-the-in-memory-telemetry' do
    use_case = instance_double(GreeterHttp::Application::GreetAndCount)
    rack_app = GreeterHttp::Adapters::RackApp.new(use_case: use_case, presenter: Object.new)
    handler = GreeterHttp::Adapters::LambdaHandler.new(app: rack_app)

    expect(rack_app.telemetry).to be_a(GreeterHttp::Adapters::InMemoryTelemetry)
    expect(handler.telemetry).to be_a(GreeterHttp::Adapters::InMemoryTelemetry)

    nil_checks = %w[rack_app.rb lambda_handler.rb].flat_map do |file|
      File.readlines(File.join(adapters_dir, file)).grep(/telemetry(&\.|\.nil\?|\s*\|\|)|(if|unless)\s+@?telemetry\b/)
    end
    expect(nil_checks).to be_empty
  end
end
