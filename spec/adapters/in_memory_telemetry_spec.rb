# frozen_string_literal: true

require 'spec_helper'
require_relative '../contracts/telemetry_contract'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# Interface this spec commits InMemoryTelemetry to (the design leaves the
# reader names open): #spans (name, attributes with String keys, status of
# :error or :unset), #metrics (kind of :count or :record, name, value,
# attributes), #invocations (carrier) and #flush_count.
RSpec.describe 'GreeterHttp::Adapters::InMemoryTelemetry',
               requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
               scenario: 'in-memory-adapter-satisfies-the-port-contract' do
  let(:telemetry) { GreeterHttp::Adapters::InMemoryTelemetry.new }

  def spans_recorded
    telemetry.spans.map do |span|
      { name: span.name, attributes: span.attributes, error: span.status == :error }
    end
  end

  def metrics_recorded
    telemetry.metrics.map { |m| { name: m.name, value: m.value, attributes: m.attributes } }
  end

  def flush_count
    telemetry.flush_count
  end

  it_behaves_like 'a telemetry port'

  it 'is a Ports::Telemetry' do
    expect(telemetry).to be_a(GreeterHttp::Ports::Telemetry)
  end

  it 'records the carrier given to each invocation' do
    carrier = { 'x-amzn-trace-id' => 'Root=1-5759e988-bd862e3fe1be46a994272793' }
    telemetry.invocation(carrier: carrier) { :handled }

    expect(telemetry.invocations.map(&:carrier)).to eq([carrier])
  end
end
