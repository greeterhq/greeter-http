# frozen_string_literal: true

require 'aws-sdk-cloudwatch'
require 'greeter_http/ports/metrics_reader'

module GreeterHttp
  module Adapters
    # MetricsReader over CloudWatch GetMetricData. The client is injected and
    # never built here. Every SDK or network failure becomes MetricsUnavailable
    # with a fixed message, so no Aws:: class or SDK text leaves the adapter.
    class CloudWatchMetricsReader < Ports::MetricsReader
      QUERY_ID = 'm'
      FAILURE_MESSAGE = 'CloudWatch is unavailable'
      SDK_ERRORS = [
        Aws::CloudWatch::Errors::ServiceError,
        Aws::Errors::MissingCredentialsError,
        Seahorse::Client::NetworkingError
      ].freeze

      # @param client [Aws::CloudWatch::Client]
      def initialize(client:)
        super()
        @client = client
      end

      # rubocop:disable Metrics/ParameterLists -- the port's signature
      def sum(namespace:, metric:, dimensions:, from:, to:, period:)
        values(query(namespace, metric, dimensions, period, 'Sum'), from, to).sum
      end

      def percentile(namespace:, metric:, dimensions:, percentile:, from:, to:)
        # One datapoint over the whole range; the most recent one when the
        # store splits the range at a boundary (results come newest first).
        period = (to - from).to_i
        values(query(namespace, metric, dimensions, period, "p#{percentile}"), from, to).first
      end
      # rubocop:enable Metrics/ParameterLists

      private

      def query(namespace, metric, dimensions, period, stat)
        { id: QUERY_ID,
          metric_stat: {
            metric: { namespace: namespace, metric_name: metric,
                      dimensions: dimensions.map { |name, value| { name: name, value: value } } },
            period: period,
            stat: stat
          },
          return_data: true }
      end

      # Every page of the query's values.
      def values(query, from, to)
        collected = []
        token = nil
        loop do
          page = @client.get_metric_data(metric_data_queries: [query], start_time: from, end_time: to,
                                         next_token: token)
          page.metric_data_results.each { |result| collected.concat(result.values) }
          token = page.next_token
          break if token.nil? || token.empty?
        end
        collected
      rescue *SDK_ERRORS
        raise Ports::MetricsReader::MetricsUnavailable, FAILURE_MESSAGE
      end
    end
  end
end
