# frozen_string_literal: true

require 'spec_helper'
require 'json'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# LambdaHandler runs every call inside telemetry.invocation(carrier:), passing
# the event headers. InMemoryTelemetry records the carrier and flush count.
RSpec.describe 'GreeterHttp::Adapters::LambdaHandler telemetry' do
  let(:fixtures) { File.expand_path('../fixtures/events', __dir__) }
  let(:event) { JSON.parse(File.read(File.join(fixtures, 'happy_path.json'))) }
  let(:telemetry) { GreeterHttp::Adapters::InMemoryTelemetry.new }
  let(:unavailable_counter) do
    Class.new do
      def increment(**)
        raise GreeterHttp::Ports::GreetingCounter::Unavailable, 'storage down'
      end
    end.new
  end

  def handler_for(counter)
    app = GreeterHttp::App.build(greeting_counter: counter, telemetry: telemetry)
    GreeterHttp::Adapters::LambdaHandler.new(app: app, telemetry: telemetry)
  end

  it 'passes the event headers as the carrier of the invocation' do
    handler_for(GreeterHttp::Adapters::InMemoryGreetingCounter.new).call(event: event)

    expect(telemetry.invocations.map(&:carrier)).to eq([event['headers']])
  end

  it 'has force-flushed the tracer provider before returning a 201',
     requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
     scenario: 'flush-after-a-successful-invocation' do
    response = handler_for(GreeterHttp::Adapters::InMemoryGreetingCounter.new).call(event: event)

    expect(response['statusCode']).to eq(201)
    expect(telemetry.flush_count).to eq(1)
  end

  it 'has force-flushed the tracer provider before returning a 503',
     requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
     scenario: 'flush-after-an-error-response' do
    response = handler_for(unavailable_counter).call(event: event)

    expect(response['statusCode']).to eq(503)
    expect(telemetry.flush_count).to eq(1)
  end

  it 'force-flushes and lets the exception propagate unchanged when the app raises',
     requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
     scenario: 'flush-when-the-app-raises' do
    exploding_app = Object.new
    exploding_app.define_singleton_method(:call) { |_env| raise ArgumentError, 'app exploded' }
    handler = GreeterHttp::Adapters::LambdaHandler.new(app: exploding_app, telemetry: telemetry)

    expect { handler.call(event: event) }.to raise_error(ArgumentError, 'app exploded')
    expect(telemetry.flush_count).to eq(1)
  end
end
