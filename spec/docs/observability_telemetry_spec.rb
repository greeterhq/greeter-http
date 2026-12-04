# frozen_string_literal: true

require 'spec_helper'

# docs/observability.md must describe the telemetry added by add-opentelemetry
# with the same names the spec uses. It verifies no OpenSpec scenario, so it
# carries no requirement tag.
RSpec.describe 'docs/observability.md telemetry section' do
  let(:text) { File.read(File.expand_path('../../docs/observability.md', __dir__)) }

  it 'names the span, the metrics, the namespace and the dimensions', :aggregate_failures do
    expect(text).to include('greeting.create')
    expect(text).to include('greeterHQ/greeter-http')
    %w[Requests Duration Synthetic Outcome].each { |name| expect(text).to include(name) }
    %w[created replayed client_error server_error].each { |outcome| expect(text).to include(outcome) }
  end
end
