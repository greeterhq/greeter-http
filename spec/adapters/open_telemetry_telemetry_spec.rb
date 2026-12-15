# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'socket'
require 'stringio'
require 'opentelemetry/sdk'
require_relative '../contracts/telemetry_contract'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# Interface this spec commits OpenTelemetryTelemetry to (the design leaves the
# constructor open): keyword arguments span_exporter: (default: OTLP/HTTP),
# endpoint:, io: (default $stdout), clock:, logger: (responds to #info(Hash),
# default stderr JSON), env: (default ENV); the readers #tracer_provider and
# #flush; and the constant FLUSH_TIMEOUT_MS.
RSpec.describe 'GreeterHttp::Adapters::OpenTelemetryTelemetry' do
  let(:adapter_class) { GreeterHttp::Adapters::OpenTelemetryTelemetry }
  let(:exporter) { OpenTelemetry::SDK::Trace::Export::InMemorySpanExporter.new }
  let(:io) { StringIO.new }
  let(:log_entries) { [] }
  let(:logger) do
    entries = log_entries
    Object.new.tap { |o| o.define_singleton_method(:info) { |entry| entries << entry } }
  end
  let(:clock) { Greeter::Core::Testing::FixedClock.new(Time.utc(2024, 6, 1, 9, 0, 0)) }
  let(:env) { {} }
  let(:telemetry) do
    adapter_class.new(span_exporter: exporter, io: io, clock: clock, logger: logger, env: env)
  end

  let(:trace_id) { '5759e988bd862e3fe1be46a994272793' }
  let(:parent_id) { '53995c3f42cd8ad8' }
  let(:trace_header) { "Root=1-5759e988-bd862e3fe1be46a994272793;Parent=#{parent_id};Sampled=1" }
  let(:other_trace_id) { '1111111122222222aaaaaaaabbbbbbbb' }
  let(:other_parent_id) { '1234567890abcdef' }
  let(:other_header) { "Root=1-11111111-22222222aaaaaaaabbbbbbbb;Parent=#{other_parent_id};Sampled=1" }

  let(:flushes) { { count: 0, observing: false } }

  # Finished spans, after forcing the batch processor to export. The flush
  # counter ignores this observation.
  def finished_spans
    flushes[:observing] = true
    telemetry.tracer_provider.force_flush
    exporter.finished_spans
  ensure
    flushes[:observing] = false
  end

  def count_flushes
    state = flushes
    allow(telemetry.tracer_provider).to receive(:force_flush).and_wrap_original do |original, *args, **kwargs|
      state[:count] += 1 unless state[:observing]
      original.call(*args, **kwargs)
    end
  end

  def emf_lines
    io.string.lines.map { |line| JSON.parse(line) }
  end

  def run_invocation(carrier: {}, name: 'greeting.create')
    telemetry.invocation(carrier: carrier) { telemetry.in_span(name) { :ok } }
    finished_spans.last
  end

  def closed_port
    server = TCPServer.new('127.0.0.1', 0)
    server.addr[1].tap { server.close }
  end

  describe 'port contract',
           requirement: 'telemetry-is-an-outbound-port-with-interchangeable-adapters',
           scenario: 'opentelemetry-adapter-satisfies-the-port-contract' do
    before { count_flushes }

    def spans_recorded
      finished_spans.map do |span|
        { name: span.name, attributes: span.attributes,
          error: span.status.code == OpenTelemetry::Trace::Status::ERROR }
      end
    end

    def metrics_recorded
      emf_lines.map do |line|
        metric = line.dig('_aws', 'CloudWatchMetrics', 0, 'Metrics', 0, 'Name')
        { name: metric, value: line[metric], attributes: line.slice('Synthetic', 'Outcome') }
      end
    end

    def flush_count
      flushes[:count]
    end

    it_behaves_like 'a telemetry port'

    it 'is a Ports::Telemetry' do
      expect(telemetry).to be_a(GreeterHttp::Ports::Telemetry)
    end
  end

  describe 'resource' do
    it 'sets service.name and service.version in code' do
      span = run_invocation
      resource = span.resource.attribute_enumerator.to_h

      expect(resource).to include('service.name' => 'greeter-http',
                                  'service.version' => GreeterHttp::VERSION)
    end

    it 'keeps service.name even when OTEL_SERVICE_NAME names something else' do
      env['OTEL_SERVICE_NAME'] = 'someone-else'

      expect(run_invocation.resource.attribute_enumerator.to_h).to include('service.name' => 'greeter-http')
    end
  end

  describe 'trace parent' do
    it 'takes the parent from _X_AMZN_TRACE_ID in preference to the header',
       requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
       scenario: 'parent-from-the-lambda-environment' do
      env['_X_AMZN_TRACE_ID'] = trace_header
      span = run_invocation(carrier: { 'x-amzn-trace-id' => other_header })

      expect(span.hex_trace_id).to eq(trace_id)
      expect(span.hex_parent_span_id).to eq(parent_id)
    end

    it 'falls back to the X-Amzn-Trace-Id header when the variable is unset',
       requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
       scenario: 'parent-from-the-header-when-the-variable-is-unset' do
      span = run_invocation(carrier: { 'X-Amzn-Trace-Id' => trace_header })

      expect(span.hex_trace_id).to eq(trace_id)
      expect(span.hex_parent_span_id).to eq(parent_id)
    end

    it 'produces a root span when neither the variable nor the header is present',
       requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed', scenario: 'no-parent-available' do
      span = run_invocation

      expect(span.parent_span_id).to eq(OpenTelemetry::Trace::INVALID_SPAN_ID)
    end

    it 'ignores a value longer than 1,024 characters and treats it as absent',
       requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
       scenario: 'over-length-trace-value-is-ignored' do
      long = "#{trace_header};Pad=#{'a' * 1_100}"
      expect(long.length).to be > 1_024

      env['_X_AMZN_TRACE_ID'] = long
      from_header = run_invocation(carrier: { 'x-amzn-trace-id' => other_header })
      expect(from_header.hex_trace_id).to eq(other_trace_id)
      expect(from_header.hex_parent_span_id).to eq(other_parent_id)

      env.delete('_X_AMZN_TRACE_ID')
      root = run_invocation(carrier: { 'x-amzn-trace-id' => long })
      expect(root.parent_span_id).to eq(OpenTelemetry::Trace::INVALID_SPAN_ID)
      expect(root.hex_trace_id).not_to eq(trace_id)
    end

    it 'ignores a malformed value and treats it as absent',
       requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
       scenario: 'malformed-trace-value-is-ignored' do
      env['_X_AMZN_TRACE_ID'] = 'not a trace header'
      from_header = run_invocation(carrier: { 'x-amzn-trace-id' => other_header })
      expect(from_header.hex_parent_span_id).to eq(other_parent_id)

      env.delete('_X_AMZN_TRACE_ID')
      root = run_invocation(carrier: { 'x-amzn-trace-id' => 'Root=;Parent=zz;;;' })
      expect(root.parent_span_id).to eq(OpenTelemetry::Trace::INVALID_SPAN_ID)
    end

    it 'force-flushes with FLUSH_TIMEOUT_MS',
       requirement: 'each-lambda-invocation-takes-its-trace-parent-and-is-flushed',
       scenario: 'flush-is-bounded' do
      allow(telemetry.tracer_provider).to receive(:force_flush).and_call_original

      telemetry.invocation(carrier: {}) { :handled }

      expect(adapter_class::FLUSH_TIMEOUT_MS).to eq(1_000)
      expect(telemetry.tracer_provider).to have_received(:force_flush)
        .with(timeout: satisfy { |seconds| (seconds * 1_000).round == adapter_class::FLUSH_TIMEOUT_MS })
    end
  end

  describe 'trace header content' do
    it 'copies nothing from a hostile header into attributes or the resource',
       requirement: 'trace-headers-cannot-inject-telemetry-content', scenario: 'hostile-trace-header' do
      hostile = "#{trace_header};service.name=evil;outcome=forged"
      env['_X_AMZN_TRACE_ID'] = hostile
      span = run_invocation(carrier: { 'x-amzn-trace-id' => hostile })

      expect(span.attributes.to_a.flatten.join(' ')).not_to match(/evil|forged/)
      expect(span.resource.attribute_enumerator.to_h).to include('service.name' => 'greeter-http')
    end
  end

  describe 'EMF output' do
    let(:attributes) { { 'Synthetic' => 'false', 'Outcome' => 'created' } }

    it 'writes one JSON line per metric with the _aws.CloudWatchMetrics block',
       requirement: 'metrics-are-emitted-as-cloudwatch-emf-lines', scenario: 'emf-line-shape' do
      env['GREETER_STACK_NAME'] = 'greeter-http-stage'
      telemetry.count('Requests', attributes: attributes)
      telemetry.record('Duration', value: 25.5, attributes: attributes)

      lines = emf_lines
      expect(lines.size).to eq(2)
      lines.each do |line|
        block = line.dig('_aws', 'CloudWatchMetrics', 0)
        expect(block).to include('Namespace' => 'greeterHQ/greeter-http',
                                 'Dimensions' => [%w[Service Stack Synthetic], %w[Service Stack Synthetic Outcome]])
        expect(line).to include('Service' => 'greeter-http', 'Stack' => 'greeter-http-stage',
                                'Synthetic' => 'false', 'Outcome' => 'created')
        expect(line['_aws']['Timestamp']).to eq((clock.now.to_f * 1000).round)
      end
      expect(lines[0]).to include('Requests' => 1)
      expect(lines[0].dig('_aws', 'CloudWatchMetrics', 0, 'Metrics'))
        .to eq([{ 'Name' => 'Requests', 'Unit' => 'Count' }])
      expect(lines[1]).to include('Duration' => 25.5)
      expect(lines[1].dig('_aws', 'CloudWatchMetrics', 0, 'Metrics'))
        .to eq([{ 'Name' => 'Duration', 'Unit' => 'Milliseconds' }])
    end

    it 'takes the Stack dimension from GREETER_STACK_NAME',
       requirement: 'metrics-are-emitted-as-cloudwatch-emf-lines', scenario: 'stack-comes-from-the-environment' do
      env['GREETER_STACK_NAME'] = 'greeter-http-stage'
      telemetry.count('Requests', attributes: attributes)
      line = emf_lines.first

      expect(line['Stack']).to eq('greeter-http-stage')
      expect(line.dig('_aws', 'CloudWatchMetrics', 0, 'Dimensions'))
        .to eq([%w[Service Stack Synthetic], %w[Service Stack Synthetic Outcome]])
    end

    it 'reports Stack as unknown when GREETER_STACK_NAME is unset or empty',
       requirement: 'metrics-are-emitted-as-cloudwatch-emf-lines',
       scenario: 'a-missing-stack-name-is-reported-as-unknown' do
      unset = adapter_class.new(span_exporter: exporter, io: io, clock: clock, logger: logger, env: {})
      empty = adapter_class.new(span_exporter: exporter, io: io, clock: clock, logger: logger,
                                env: { 'GREETER_STACK_NAME' => '' })
      unset.count('Requests', attributes: attributes)
      empty.count('Requests', attributes: attributes)

      expect(emf_lines.map { |line| line['Stack'] }).to eq(%w[unknown unknown])
    end

    it 'writes only EMF JSON and nothing from the SDK while the collector is unreachable',
       requirement: 'metrics-are-emitted-as-cloudwatch-emf-lines', scenario: 'nothing-else-is-written-to-stdout' do
      dead = adapter_class.new(endpoint: "http://127.0.0.1:#{closed_port}", io: io, clock: clock,
                               logger: logger, env: env)

      expect do
        dead.invocation(carrier: {}) do
          dead.in_span('greeting.create') { :ok }
          dead.count('Requests', attributes: attributes)
        end
        OpenTelemetry.logger.error('sdk noise that must go nowhere')
      end.not_to output.to_stdout_from_any_process

      expect(io.string.lines.size).to eq(1)
      expect(emf_lines.first.dig('_aws', 'CloudWatchMetrics', 0, 'Namespace')).to eq('greeterHQ/greeter-http')
    end
  end

  describe 'failures' do
    it 'returns the block value and logs exactly one line when the collector refuses connections',
       requirement: 'telemetry-failures-never-fail-a-request', scenario: 'collector-unreachable' do
      dead = adapter_class.new(endpoint: "http://127.0.0.1:#{closed_port}", io: io, clock: clock,
                               logger: logger, env: env)

      result = dead.invocation(carrier: {}) { dead.in_span('greeting.create') { :created } }

      expect(result).to eq(:created)
      expect(log_entries.size).to eq(1)
    end

    it 'writes exactly one sanitised line per invocation however many errors the SDK reports',
       requirement: 'telemetry-failures-never-fail-a-request', scenario: 'export-failure-log-is-sanitised' do
      leaky = 'POST http://collector.internal:4318/v1/traces failed: Authorization: Bearer s3cr3t-token ' \
              'x-api-key: k-123 body={"name":"Alice Bonsu"}'

      telemetry.invocation(carrier: {}) do
        2.times { OpenTelemetry.handle_error(exception: RuntimeError.new(leaky), message: leaky) }
      end

      expect(log_entries.size).to eq(1)
      line = JSON.generate(log_entries.first)
      expect(line).to include('RuntimeError')
      %w[collector.internal Authorization Bearer s3cr3t-token k-123 Alice Bonsu /v1/traces].each do |leak|
        expect(line).not_to include(leak)
      end
    end

    it 'logs again in the next invocation' do
      2.times do
        telemetry.invocation(carrier: {}) { OpenTelemetry.handle_error(message: 'export failed') }
      end

      expect(log_entries.size).to eq(2)
    end

    it 'does not raise when writing a metric fails' do
      broken_io = Object.new.tap { |o| o.define_singleton_method(:write) { |*| raise IOError, 'closed' } }
      broken = adapter_class.new(span_exporter: exporter, io: broken_io, clock: clock, logger: logger, env: env)

      expect { broken.count('Requests', attributes: { 'Synthetic' => 'false', 'Outcome' => 'created' }) }
        .not_to raise_error
    end

    it 'returns the block value when the flush itself raises' do
      allow(telemetry.tracer_provider).to receive(:force_flush).and_raise(IOError, 'flush failed')

      expect(telemetry.invocation(carrier: {}) { :handled }).to eq(:handled)
    end

    it 'runs the block when starting a span fails' do
      allow(telemetry.tracer_provider).to receive(:tracer).and_raise(IOError, 'no tracer')

      expect(telemetry.in_span('greeting.create') { :handled }).to eq(:handled)
    end
  end
end
