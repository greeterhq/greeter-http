# frozen_string_literal: true

module GreeterHttp
  module Ports
    # Abstract outbound port: reads metric figures for the SLO report. The
    # concrete implementation lives in adapters/ and maps its client's errors to
    # MetricsUnavailable, so nothing vendor-named crosses into application/.
    class MetricsReader
      # Raised when the metrics store cannot answer. The message is fixed text:
      # it never carries a vendor error class or message.
      class MetricsUnavailable < StandardError; end

      # The total of a metric over a range.
      #
      # @param namespace [String]
      # @param metric [String]
      # @param dimensions [Hash{String=>String}]
      # @param from [Time] start of the range
      # @param to [Time] end of the range
      # @param period [Integer] seconds per datapoint the store reads
      # @return [Numeric] the sum, 0 when there are no datapoints
      # @raise [MetricsUnavailable]
      # rubocop:disable Metrics/ParameterLists -- a metric query is these six values
      def sum(namespace:, metric:, dimensions:, from:, to:, period:)
        raise NotImplementedError, "#{self.class}#sum is not implemented"
      end

      # A percentile of a metric over a range.
      #
      # @param percentile [Integer] for example 95
      # @return [Float, nil] the value, nil when there are no datapoints
      # @raise [MetricsUnavailable]
      def percentile(namespace:, metric:, dimensions:, percentile:, from:, to:)
        raise NotImplementedError, "#{self.class}#percentile is not implemented"
      end
      # rubocop:enable Metrics/ParameterLists
    end
  end
end
