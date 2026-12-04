# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'rack'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# The wiring is read through public readers: VersionHeaders#app, and
# RackApp#telemetry and LambdaHandler#telemetry.
RSpec.describe 'telemetry composition in GreeterHttp::App' do
  let(:counter) { GreeterHttp::Adapters::InMemoryGreetingCounter.new }
  let(:event) do
    JSON.parse(File.read(File.expand_path('../fixtures/events/happy_path.json', __dir__)))
  end

  # spec/support/openapi_contract.rb prepends a module to App.build that wraps
  # every result in OpenapiContract::Checked, which has no readers. Calling the
  # original build gives the real VersionHeaders, whose #app is the RackApp.
  def unwrapped_build(**options)
    original = GreeterHttp::App.method(:build)
    original = original.super_method while original.super_method
    original.call(**options)
  end

  it 'builds the Rack app with an InMemoryTelemetry when none is given',
     requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
     scenario: 'default-build-uses-the-in-memory-adapter' do
    app = unwrapped_build(greeting_counter: counter)

    expect(app.app.telemetry).to be_a(GreeterHttp::Adapters::InMemoryTelemetry)
  end

  it 'records the greeting span on an injected telemetry' do
    telemetry = GreeterHttp::Adapters::InMemoryTelemetry.new
    app = GreeterHttp::App.build(greeting_counter: counter, telemetry: telemetry)

    app.call(Rack::MockRequest.env_for('/greetings', method: 'POST', input: '{"name":"alice bonsu"}',
                                                     'CONTENT_TYPE' => 'application/json',
                                                     'HTTP_IDEMPOTENCY_KEY' => 'composition-key'))

    expect(telemetry.spans.map(&:name)).to include('greeting.create')
  end

  it 'wires one OpenTelemetryTelemetry into the handler and the Rack app it wraps',
     requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
     scenario: 'lambda-handler-is-wired-with-the-opentelemetry-adapter' do
    handler = GreeterHttp::App.build_handler(greeting_counter: counter)
    telemetry = handler.telemetry
    allow(telemetry).to receive(:in_span).and_call_original

    response = handler.call(event: event)

    expect(telemetry).to be_a(GreeterHttp::Adapters::OpenTelemetryTelemetry)
    expect(response['statusCode']).to eq(201)
    # The Rack app inside the handler opened its span on the handler's own instance.
    expect(telemetry).to have_received(:in_span).with('greeting.create', any_args)
  end
end
