# frozen_string_literal: true

module GreeterHttp
  module Ports
    # Abstract outbound port: spans and metrics. Concrete implementations live in
    # adapters/ (one for tests, one for Lambda).
    #
    # The span handle yielded by #in_span responds to:
    #   #set(key, value)        add an attribute
    #   #record_error(type)     mark the span as an error and set error.type to
    #                           `type`, a short code (never an exception message)
    #
    # Metric attributes are the CloudWatch dimensions Synthetic and Outcome,
    # both Strings.
    class Telemetry
      # Runs the block inside a span and returns the block's value.
      #
      # @param name [String] span name
      # @param attributes [Hash{String=>Object}] initial span attributes
      # @yieldparam span the span handle described above
      def in_span(name, attributes: {})
        raise NotImplementedError, "#{self.class}#in_span is not implemented"
      end

      # @param metric [String] metric name, for example "Requests"
      # @param value [Numeric] amount to count
      # @param attributes [Hash{String=>String}] dimension values
      def count(metric, value: 1, attributes: {})
        raise NotImplementedError, "#{self.class}#count is not implemented"
      end

      # @param metric [String] metric name, for example "Duration" (milliseconds)
      # @param value [Numeric] measured value
      # @param attributes [Hash{String=>String}] dimension values
      def record(metric, value:, attributes: {})
        raise NotImplementedError, "#{self.class}#record is not implemented"
      end

      # Wraps one Lambda invocation. Only the Lambda handler calls this. It takes
      # the trace parent from the invocation, runs the block exactly once,
      # returns the block's value, and flushes pending telemetry before
      # returning, also when the block raises.
      #
      # @param carrier [Hash] the request headers of the invocation
      def invocation(carrier:)
        raise NotImplementedError, "#{self.class}#invocation is not implemented"
      end
    end
  end
end
