# frozen_string_literal: true

require 'spec_helper'

# Red test for the add-opentelemetry change: the Telemetry port is abstract,
# like Ports::GreetingCounter. It verifies no OpenSpec scenario, so it carries
# no requirement tag.
RSpec.describe 'GreeterHttp::Ports::Telemetry' do
  subject(:port) { GreeterHttp::Ports::Telemetry.new }

  it 'leaves every method abstract' do
    expect { port.in_span('x') { nil } }.to raise_error(NotImplementedError)
    expect { port.count('x') }.to raise_error(NotImplementedError)
    expect { port.record('x', value: 1) }.to raise_error(NotImplementedError)
    expect { port.invocation(carrier: {}) { nil } }.to raise_error(NotImplementedError)
  end
end
