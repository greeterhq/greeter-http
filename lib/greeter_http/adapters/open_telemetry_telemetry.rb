# frozen_string_literal: true

require 'json'
require 'logger'
require 'opentelemetry/sdk'
require 'opentelemetry/exporter/otlp'
require 'opentelemetry/propagator/xray'

require 'greeter_http/ports/telemetry'
require 'greeter_http/version'
require 'greeter_http/adapters/system_clock'

module GreeterHttp
  module Adapters
    # Telemetry adapter for Lambda. Spans go through the OpenTelemetry Ruby SDK
    # and the OTLP/HTTP exporter to the ADOT collector layer on localhost, with
    # the X-Ray propagator so spans join the X-Amzn-Trace-Id trace. Metrics are
    # CloudWatch EMF JSON lines on stdout.
    #
    # Nothing here may fail a request: every call rescues StandardError, runs the
    # caller's block regardless, and reports a failure at most once per
    # invocation, as the error class and a fixed message only (exporter errors
    # can carry URLs, headers or request bodies).
    class OpenTelemetryTelemetry < Ports::Telemetry
      SERVICE_NAME = 'greeter-http'
      NAMESPACE = 'greeterHQ/greeter-http'
      DIMENSIONS = [%w[Service Stack Synthetic], %w[Service Stack Synthetic Outcome]].freeze
      UNKNOWN_STACK = 'unknown'
      UNITS = { 'Requests' => 'Count', 'Duration' => 'Milliseconds' }.freeze
      DEFAULT_ENDPOINT = 'http://localhost:4318'
      TRACER_NAME = 'greeter-http'
      # The key the X-Ray propagator reads. Header lookup ignores case.
      TRACE_HEADER = 'X-Amzn-Trace-Id'
      TRACE_ENV = '_X_AMZN_TRACE_ID'

      # The collector is the ADOT extension on localhost in the same sandbox, so
      # a healthy flush is a local call that takes milliseconds. One second is
      # far above that and bounds how long an unreachable or stuck collector can
      # delay each invocation.
      FLUSH_TIMEOUT_MS = 1_000

      # A trace value longer than this is ignored (a real header is under 200).
      MAX_TRACE_VALUE_LENGTH = 1_024

      FAILURE_MESSAGE = 'telemetry export failed'

      # Logger used when none is injected: one JSON line on stderr.
      class StderrLogger
        def info(fields)
          warn JSON.generate({ 'service' => SERVICE_NAME }.merge(fields))
        end
      end

      # Span handle used when no span could be started, so callers still run.
      class NullSpan
        def set(_key, _value); end

        def record_error(_type); end
      end

      # Span handle over an OpenTelemetry span.
      class Handle
        def initialize(span, reporter)
          @span = span
          @reporter = reporter
        end

        def set(key, value)
          @span.set_attribute(key.to_s, value)
        rescue StandardError => e
          @reporter.call(e)
        end

        def record_error(type)
          @span.status = OpenTelemetry::Trace::Status.error
          @span.set_attribute('error.type', type.to_s)
        rescue StandardError => e
          @reporter.call(e)
        end
      end

      attr_reader :tracer_provider

      # @param span_exporter [#export, nil] defaults to the OTLP/HTTP exporter
      # @param endpoint [String, nil] collector base URL; defaults to
      #   OTEL_EXPORTER_OTLP_ENDPOINT, then http://localhost:4318
      # @param io [#write] where EMF lines go
      # @param clock [#now] timestamps for EMF lines
      # @param logger [#info] receives one hash per failure report
      # @param env [Hash] environment (for _X_AMZN_TRACE_ID and the endpoint)
      # rubocop:disable-next Metrics/ParameterLists, Naming/MethodParameterName -- keyword collaborators, `io` is the standard name
      def initialize(span_exporter: nil, endpoint: nil, io: $stdout, clock: SystemClock.new,
                     logger: StderrLogger.new, env: ENV)
        super()
        @io = io
        @io.sync = true if @io.respond_to?(:sync=)
        @clock = clock
        @logger = logger
        @env = env
        @stack = stack_name(env)
        @failure_logged = false
        @propagator = OpenTelemetry::Propagator::XRay::TextMapPropagator.new
        silence_sdk
        @tracer_provider = build_tracer_provider(span_exporter || build_exporter(endpoint))
      end

      def in_span(name, attributes: {}, &)
        tracer = safely { @tracer_provider.tracer(TRACER_NAME) }
        return yield(NullSpan.new) unless tracer

        run_in_span(tracer, name, attributes, &)
      end

      def count(metric, value: 1, attributes: {})
        emit(metric, value, attributes)
      end

      def record(metric, value:, attributes: {})
        emit(metric, value, attributes)
      end

      def invocation(carrier:, &)
        @failure_logged = false
        context = safely { parent_context(carrier) }
        begin
          context ? OpenTelemetry::Context.with_current(context, &) : yield
        ensure
          flush
        end
      end

      # Exports pending spans, waiting at most FLUSH_TIMEOUT_MS.
      def flush
        @tracer_provider.force_flush(timeout: FLUSH_TIMEOUT_MS / 1000.0)
      rescue StandardError => e
        report(e)
      end

      private

      # Replaces the SDK logger (it would write to stdout, mixing with EMF lines)
      # and routes SDK errors to #report.
      def silence_sdk
        OpenTelemetry.logger = Logger.new(File::NULL)
        OpenTelemetry.error_handler = ->(exception: nil, message: nil) { report(exception || message) }
      end

      def build_tracer_provider(exporter)
        resource = OpenTelemetry::SDK::Resources::Resource.create(
          'service.name' => SERVICE_NAME, 'service.version' => GreeterHttp::VERSION
        )
        OpenTelemetry::SDK::Trace::TracerProvider.new(resource: resource).tap do |provider|
          provider.add_span_processor(OpenTelemetry::SDK::Trace::Export::BatchSpanProcessor.new(exporter))
        end
      end

      def build_exporter(endpoint)
        base = endpoint || @env.fetch('OTEL_EXPORTER_OTLP_ENDPOINT', DEFAULT_ENDPOINT)
        OpenTelemetry::Exporter::OTLP::Exporter.new(endpoint: "#{base.chomp('/')}/v1/traces")
      end

      # Starts the span and runs the caller's block once. A failure to start the
      # span runs the block without one; a failure inside the block propagates.
      def run_in_span(tracer, name, attributes)
        yielded = false
        begin
          tracer.in_span(name, attributes: clean(attributes)) do |span|
            yielded = true
            yield Handle.new(span, method(:report))
          end
        rescue StandardError => e
          raise if yielded

          report(e)
          yield NullSpan.new
        end
      end

      def clean(attributes)
        attributes.to_h { |key, value| [key.to_s, value] }.compact
      end

      def emit(metric, value, attributes)
        line = metric_line(metric, value, attributes)
        @io.write("#{JSON.generate(line)}\n")
      rescue StandardError => e
        report(e)
      end

      # The stack this function runs in (GREETER_STACK_NAME), so each stack's
      # alarms read only its own series.
      def stack_name(env)
        name = env['GREETER_STACK_NAME'].to_s.strip
        name.empty? ? UNKNOWN_STACK : name
      end

      def metric_line(metric, value, attributes)
        {
          '_aws' => {
            'Timestamp' => (@clock.now.to_f * 1000).round,
            'CloudWatchMetrics' => [{
              'Namespace' => NAMESPACE,
              'Dimensions' => DIMENSIONS,
              'Metrics' => [{ 'Name' => metric, 'Unit' => UNITS.fetch(metric, 'None') }]
            }]
          },
          'Service' => SERVICE_NAME,
          'Stack' => @stack
        }.merge(attributes.transform_keys(&:to_s)).merge(metric => value)
      end

      # The parent context for an invocation: _X_AMZN_TRACE_ID first, then the
      # X-Amzn-Trace-Id header. A value that is too long or not a valid X-Ray
      # trace header counts as absent. Only the trace id, parent id and sampled
      # flag are read; nothing becomes an attribute.
      def parent_context(carrier)
        trace_context(@env[TRACE_ENV]) || trace_context(safely { header_value(carrier) })
      end

      def header_value(carrier)
        carrier.each { |key, value| return value if key.to_s.casecmp?(TRACE_HEADER) }
        nil
      end

      def trace_context(value)
        return nil unless value.is_a?(String) && !value.empty? && value.length <= MAX_TRACE_VALUE_LENGTH

        context = @propagator.extract({ TRACE_HEADER => value }, context: OpenTelemetry::Context.empty)
        context if OpenTelemetry::Trace.current_span(context).context.valid?
      end

      def safely
        yield
      rescue StandardError => e
        report(e)
        nil
      end

      # Logs at most one line per invocation: the error class and a fixed
      # message. Never the exception message, which can carry URLs, headers or
      # request bodies.
      def report(error)
        return if @failure_logged

        @failure_logged = true
        error_class = error.is_a?(Exception) ? error.class.name : 'unknown'
        @logger.info('error_class' => error_class, 'message' => FAILURE_MESSAGE)
      rescue StandardError
        nil
      end
    end
  end
end
