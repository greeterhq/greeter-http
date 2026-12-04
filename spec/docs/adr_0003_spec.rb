# frozen_string_literal: true

require 'spec_helper'

# ADR 0003 of the add-opentelemetry change. The generic ADR layout is checked by
# spec/docs/adr_spec.rb; this spec checks what 0003 must record. It verifies no
# OpenSpec scenario, so it carries no requirement tag.
RSpec.describe 'ADR 0003 telemetry port and backends' do
  let(:path) { File.expand_path('../../docs/adr/0003-telemetry-port-and-backends.md', __dir__) }
  let(:text) { File.exist?(path) ? File.read(path) : '' }

  it 'exists' do
    expect(File).to exist(path)
  end

  it 'has Status, Context, Decision and Consequences headings', :aggregate_failures do
    %w[Status Context Decision Consequences].each do |heading|
      expect(text).to match(/^\#{1,3}\s+#{heading}\b/), "no #{heading} heading"
    end
  end

  it 'explains OpenTelemetry for traces and EMF for SLO metrics' do
    expect(text).to match(/OpenTelemetry|OTel/)
    expect(text).to include('EMF')
    expect(text).to include('X-Ray')
  end

  it 'records the accepted wildcard finding on the X-Ray statement and why it has no condition' do
    expect(text).to include('xray:PutSpans')
    expect(text).to include('aws:ResourceAccount')
    expect(text).to match(/no resource types/i)
  end

  it 'records the accepted header-forced-sampling finding' do
    expect(text).to include('Sampled=1')
  end

  it 'records the cold-start gate' do
    expect(text).to include('bin/cold-start-gate')
    expect(text).to include('50 ms')
  end
end
