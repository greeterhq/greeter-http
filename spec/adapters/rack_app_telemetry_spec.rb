# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'digest'
require 'securerandom'
require 'stringio'
require 'rack'
require 'opentelemetry/sdk'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# Drives RackApp with a telemetry: keyword. Most examples use InMemoryTelemetry
# (spans, metrics); the no-raw-name examples also run the OpenTelemetry adapter
# so the EMF lines and exported spans are scanned.
RSpec.describe 'GreeterHttp::Adapters::RackApp telemetry' do
  let(:telemetry) { GreeterHttp::Adapters::InMemoryTelemetry.new }
  let(:counter) { GreeterHttp::Adapters::InMemoryGreetingCounter.new }
  let(:log_entries) { [] }
  let(:logger) do
    entries = log_entries
    Object.new.tap { |o| o.define_singleton_method(:info) { |entry| entries << entry } }
  end

  let(:unavailable_counter) do
    Class.new do
      def increment(**)
        raise GreeterHttp::Ports::GreetingCounter::Unavailable, 'storage down for Alice Bonsu'
      end
    end.new
  end

  # The existing log line writes err.message (a known existing issue, out of
  # scope), so the no-raw-value examples use a message that carries no value.
  let(:quiet_unavailable_counter) do
    Class.new do
      def increment(**)
        raise GreeterHttp::Ports::GreetingCounter::Unavailable, 'storage down'
      end
    end.new
  end

  def build_rack_app(greeting_counter: counter, telemetry: self.telemetry)
    use_case = GreeterHttp::Application::GreetAndCount.new(
      greeting_service: Greeter::Core::Domain::GreetingService.new(
        clock: GreeterHttp::Adapters::SystemClock.new
      ),
      greeting_counter: greeting_counter
    )
    GreeterHttp::Adapters::RackApp.new(
      use_case: use_case, presenter: GreeterHttp::Adapters::JsonPresenter.new,
      logger: logger, telemetry: telemetry
    )
  end

  def post(app, name: 'Alice Bonsu', key: SecureRandom.uuid, synthetic: nil, body: nil)
    env = {
      'REQUEST_METHOD' => 'POST', 'PATH_INFO' => '/greetings', 'CONTENT_TYPE' => 'application/json',
      'rack.input' => StringIO.new(body || JSON.generate('name' => name))
    }
    env['HTTP_IDEMPOTENCY_KEY'] = key if key
    env['HTTP_X_GREETER_SYNTHETIC'] = synthetic if synthetic
    app.call(env)
  end

  # The single element of a list, failing with the list size otherwise.
  def only(list)
    expect(list.size).to eq(1), "expected exactly one entry, got #{list.size}"
    list.first
  end

  def greeting_spans(adapter = telemetry)
    adapter.spans.select { |span| span.name == 'greeting.create' }
  end

  def metric(name, adapter = telemetry)
    adapter.metrics.select { |m| m.name == name }
  end

  def metric_attributes(outcome, synthetic: 'false')
    { 'Synthetic' => synthetic, 'Outcome' => outcome }
  end

  describe 'the greeting.create span' do
    it 'records outcome=created and the core version, with no error',
       requirement: 'a-greeting-request-is-traced-with-its-outcome',
       scenario: 'created-greeting' do
      status, = post(build_rack_app)

      expect(status).to eq(201)
      span = only(greeting_spans)
      expect(span.attributes).to include('outcome' => 'created',
                                         'greeter_core_version' => Greeter::Core::VERSION)
      expect(span.status).not_to eq(:error)
    end

    it 'records outcome=replayed when the key is replayed',
       requirement: 'a-greeting-request-is-traced-with-its-outcome',
       scenario: 'replayed-greeting' do
      app = build_rack_app
      post(app, key: 'replay-key')
      status, = post(app, key: 'replay-key')

      expect(status).to eq(200)
      expect(greeting_spans.last.attributes).to include('outcome' => 'replayed')
    end

    it 'records outcome=invalid_name without an error and writes no counter',
       requirement: 'a-greeting-request-is-traced-with-its-outcome',
       scenario: 'invalid-name' do
      allow(counter).to receive(:increment).and_call_original

      status, _, body = post(build_rack_app, name: '')

      expect(status).to eq(422)
      expect(JSON.parse(body.join)).to include('error' => 'invalid_name')
      span = only(greeting_spans)
      expect(span.attributes).to include('outcome' => 'invalid_name')
      expect(span.status).not_to eq(:error)
      expect(counter).not_to have_received(:increment)
    end

    it 'records outcome=unavailable, ERROR status and error.type, and answers 503 with Retry-After',
       requirement: 'a-greeting-request-is-traced-with-its-outcome', scenario: 'storage-unavailable' do
      status, headers, = post(build_rack_app(greeting_counter: unavailable_counter))

      expect(status).to eq(503)
      expect(headers.transform_keys(&:downcase)).to include('retry-after')
      span = only(greeting_spans)
      expect(span.attributes).to include('outcome' => 'unavailable', 'error.type' => 'unavailable')
      expect(span.status).to eq(:error)
    end

    it 'sets error.type to the outcome code and never to message text or the name',
       requirement: 'a-greeting-request-is-traced-with-its-outcome', scenario: 'error-type-carries-no-message-text' do
      post(build_rack_app(greeting_counter: unavailable_counter))

      span = only(greeting_spans)
      expect(span.attributes['error.type']).to eq('unavailable')
      serialized = JSON.generate(span.attributes)
      expect(serialized).not_to include('Alice Bonsu')
      expect(serialized).not_to include('storage down')
    end
  end

  describe 'the Requests and Duration metrics' do
    it 'counts Requests once and records Duration for a created request',
       requirement: 'every-request-emits-requests-and-duration-metrics',
       scenario: 'created-request' do
      post(build_rack_app)

      requests = metric('Requests')
      durations = metric('Duration')
      expect(requests.size).to eq(1)
      expect(requests.first.value).to eq(1)
      expect(requests.first.attributes).to eq(metric_attributes('created'))
      expect(durations.size).to eq(1)
      expect(durations.first.value).to be_a(Numeric).and be >= 0
      expect(durations.first.attributes).to eq(metric_attributes('created'))
    end

    it 'carries Synthetic=true and Outcome=replayed for a synthetic replay',
       requirement: 'every-request-emits-requests-and-duration-metrics',
       scenario: 'replayed-synthetic-request' do
      app = build_rack_app
      post(app, key: 'synthetic-key', synthetic: 'true')
      telemetry.metrics.clear
      post(app, key: 'synthetic-key', synthetic: 'true')

      expect(only(metric('Requests')).attributes).to eq(metric_attributes('replayed', synthetic: 'true'))
      expect(only(metric('Duration')).attributes).to eq(metric_attributes('replayed', synthetic: 'true'))
    end

    it 'reports 422, 400, 409 and 413 as client_error',
       requirement: 'every-request-emits-requests-and-duration-metrics',
       scenario: 'client-error' do
      app = build_rack_app
      post(app, key: 'reused', name: 'Alice Bonsu')
      requests = {
        422 => -> { post(app, name: '') },
        400 => -> { post(app, body: '{"name": ') },
        409 => -> { post(app, key: 'reused', name: 'Bob Jones') },
        413 => -> { post(app, body: JSON.generate('name' => 'a' * 9_000)) }
      }

      requests.each do |expected_status, call|
        telemetry.metrics.clear
        status, = call.call

        expect(status).to eq(expected_status)
        expect(only(metric('Requests')).attributes).to eq(metric_attributes('client_error'))
        expect(only(metric('Duration')).attributes).to eq(metric_attributes('client_error'))
      end
    end

    it 'reports 503 as server_error',
       requirement: 'every-request-emits-requests-and-duration-metrics',
       scenario: 'server-error' do
      status, = post(build_rack_app(greeting_counter: unavailable_counter))

      expect(status).to eq(503)
      expect(only(metric('Requests')).attributes).to eq(metric_attributes('server_error'))
      expect(only(metric('Duration')).attributes).to eq(metric_attributes('server_error'))
    end

    it 'still counts the request once when the name is invalid and writes no counter',
       requirement: 'every-request-emits-requests-and-duration-metrics', scenario: 'invalid-name-writes-no-counter' do
      allow(counter).to receive(:increment).and_call_original

      status, = post(build_rack_app, name: '')

      expect(status).to eq(422)
      expect(counter).not_to have_received(:increment)
      expect(only(metric('Requests')).attributes).to eq(metric_attributes('client_error'))
    end
  end

  describe 'telemetry failures' do
    it 'leaves the response unchanged when the adapter raises while recording a metric',
       requirement: 'telemetry-failures-never-fail-a-request', scenario: 'telemetry-adapter-raises' do
      raising = Class.new(GreeterHttp::Adapters::InMemoryTelemetry) do
        def count(*, **) = raise('metrics backend down')
        def record(*, **) = raise('metrics backend down')
      end.new

      status, _, body = post(build_rack_app(telemetry: raising))

      expect(status).to eq(201)
      expect(JSON.parse(body.join)).to include('count' => 1)
    end
  end

  describe 'raw values in telemetry' do
    let(:exporter) { OpenTelemetry::SDK::Trace::Export::InMemorySpanExporter.new }
    let(:io) { StringIO.new }
    let(:otel) do
      GreeterHttp::Adapters::OpenTelemetryTelemetry.new(
        span_exporter: exporter, io: io, logger: logger, env: {},
        clock: Greeter::Core::Testing::FixedClock.new
      )
    end

    # Everything a request leaves behind: exported spans, EMF lines, log entries.
    def signals
      otel.tracer_provider.force_flush
      spans = exporter.finished_spans.map { |s| { name: s.name, attributes: s.attributes } }
      JSON.generate(spans: spans, emf: io.string, logs: log_entries)
    end

    def run_cases(first_name:, key:, hostile_name: 'Alice <Bonsu>')
      app = build_rack_app(telemetry: otel)
      post(app, name: first_name, key: key)
      post(app, name: first_name, key: key)
      post(app, name: hostile_name, key: SecureRandom.uuid)
      post(app, name: 'Bob Jones', key: key)
      unavailable_app = build_rack_app(greeting_counter: quiet_unavailable_counter, telemetry: otel)
      post(unavailable_app, name: first_name, key: SecureRandom.uuid)
    end

    it 'never contains the raw guest name and carries name_hash on the span',
requirement: 'telemetry-never-contains-the-raw-guest-name-or-idempotency-key',
scenario: 'name-absent-from-every-signal' do
      run_cases(first_name: 'Alice Bonsu', key: SecureRandom.uuid)

      expect(signals).not_to include('Alice Bonsu')
      expect(signals).not_to include('Alice <Bonsu>')
      span = exporter.finished_spans.find { |s| s.name == 'greeting.create' }
      expect(span.attributes['name_hash']).to eq("sha256:#{Digest::SHA256.hexdigest('Alice Bonsu')}")
    end

    it 'never contains the Idempotency-Key value',
       requirement: 'telemetry-never-contains-the-raw-guest-name-or-idempotency-key',
       scenario: 'idempotency-key-absent-from-every-signal' do
      run_cases(first_name: 'Alice Bonsu', key: 'key-4f1c9a')

      expect(signals).not_to include('key-4f1c9a')
    end
  end
end
