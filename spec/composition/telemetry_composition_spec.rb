# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'rack'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# The wiring is read through public readers: #app on each wrapper, and
# RackApp#telemetry and LambdaHandler#telemetry.
RSpec.describe 'telemetry composition in GreeterHttp::App' do
  let(:counter) { GreeterHttp::Adapters::InMemoryGreetingCounter.new }
  let(:event) do
    JSON.parse(File.read(File.expand_path('../fixtures/events/happy_path.json', __dir__)))
  end

  # spec/support/openapi_contract.rb prepends a module to App.build that wraps
  # every result in OpenapiContract::Checked, which has no readers. Calling the
  # original build gives the real wrapper chain (SecurityHeaders and
  # VersionHeaders around the RackApp), which rack_app_in walks.
  def unwrapped_build(**options)
    original = GreeterHttp::App.method(:build)
    original = original.super_method while original.super_method
    original.call(**options)
  end

  # Calls #app on each wrapper until it reaches the RackApp, whatever the depth.
  def rack_app_in(app)
    node = app
    until node.is_a?(GreeterHttp::Adapters::RackApp)
      raise "expected a wrapper with #app or a RackApp, got #{node.class}" unless node.respond_to?(:app)

      node = node.app
    end
    node
  end

  it 'builds the Rack app with an InMemoryTelemetry when none is given',
     requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
     scenario: 'default-build-uses-the-in-memory-adapter' do
    app = unwrapped_build(greeting_counter: counter)

    expect(rack_app_in(app).telemetry).to be_a(GreeterHttp::Adapters::InMemoryTelemetry)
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
    # The default adapter builds an OTLP exporter from OTEL_EXPORTER_OTLP_ENDPOINT.
    # Standing an in-memory exporter in for it keeps the real adapter and its
    # default wiring, and nothing is sent to any collector. The have_received
    # check below fails if the stub was not the exporter that was built.
    span_exporter = OpenTelemetry::SDK::Trace::Export::InMemorySpanExporter.new
    allow(OpenTelemetry::Exporter::OTLP::Exporter).to receive(:new).and_return(span_exporter)

    handler = GreeterHttp::App.build_handler(greeting_counter: counter)
    telemetry = handler.telemetry
    allow(telemetry).to receive(:in_span).and_call_original

    response = handler.call(event: event)

    expect(OpenTelemetry::Exporter::OTLP::Exporter).to have_received(:new)
    expect(telemetry).to be_a(GreeterHttp::Adapters::OpenTelemetryTelemetry)
    expect(response['statusCode']).to eq(201)
    # The Rack app inside the handler opened its span on the handler's own instance.
    expect(telemetry).to have_received(:in_span).with('greeting.create', any_args)
  end
end
