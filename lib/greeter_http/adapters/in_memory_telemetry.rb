# frozen_string_literal: true

require 'greeter_http/ports/telemetry'

module GreeterHttp
  module Adapters
    # Telemetry adapter that keeps everything in memory, for tests and local
    # runs: spans, metrics, invocations and the number of flushes.
    class InMemoryTelemetry < Ports::Telemetry
      # A recorded span. Also the span handle yielded by #in_span.
      class Span
        attr_reader :name, :attributes, :status

        def initialize(name, attributes)
          @name = name
          @attributes = attributes.transform_keys(&:to_s)
          @status = :unset
        end

        def set(key, value)
          @attributes[key.to_s] = value
        end

        def record_error(type)
          @status = :error
          @attributes['error.type'] = type.to_s
        end
      end

      Metric = Struct.new(:kind, :name, :value, :attributes)
      Invocation = Struct.new(:carrier)

      attr_reader :spans, :metrics, :invocations, :flush_count

      def initialize
        super
        @spans = []
        @metrics = []
        @invocations = []
        @flush_count = 0
      end

      def in_span(name, attributes: {})
        span = Span.new(name, attributes)
        @spans << span
        yield span
      end

      def count(metric, value: 1, attributes: {})
        @metrics << Metric.new(:count, metric, value, attributes)
      end

      def record(metric, value:, attributes: {})
        @metrics << Metric.new(:record, metric, value, attributes)
      end

      def invocation(carrier:)
        @invocations << Invocation.new(carrier)
        yield
      ensure
        @flush_count += 1
      end
    end
  end
end
