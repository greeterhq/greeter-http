# frozen_string_literal: true

require 'time'

module GreeterHttp
  module Application
    # Builds the SLO report from docs/slos.yaml's SLOs and a MetricsReader.
    #
    # Figures: error_ratio(w) = bad(w) / total(w);
    #   sli = 1 - error_ratio(28d);
    #   budget_remaining = 1 - error_ratio(28d) / (1 - objective), negative when
    #     the budget is overspent;
    #   burn_rate_N = error_ratio(N) / (1 - objective).
    # A figure whose window had no requests is nil. The latency entry reports
    # the percentile and has no budget or burn rate: a percentile threshold has
    # no event budget.
    class BuildSloReport
      SCHEMA = 'greeterhq.slo-report.v1'
      DAY = 24 * 3600
      # Window seconds and the datapoint period read for each of them.
      LONG = [28 * DAY, 3600].freeze
      SIX_HOURS = [6 * 3600, 300].freeze
      ONE_HOUR = [3600, 60].freeze

      # @param slos [Array<Hash>] the `slos` list of docs/slos.yaml
      # @param stack [String] replaces $STACK in the SLI dimensions
      # @param api_id [String] the HTTP API id for the latency SLO
      # @param metrics_reader [Ports::MetricsReader]
      # @param clock [#now]
      def initialize(slos:, stack:, api_id:, metrics_reader:, clock:)
        @slos = slos
        @stack = stack
        @api_id = api_id
        @reader = metrics_reader
        @clock = clock
      end

      # @return [Hash] the report, JSON-ready
      # @raise [Ports::MetricsReader::MetricsUnavailable]
      def call
        now = @clock.now
        { 'schema' => SCHEMA,
          'generated_at' => now.utc.iso8601,
          'stack' => @stack,
          'slos' => @slos.map { |slo| entry(slo, now) } }
      end

      private

      def entry(slo, now)
        slo.key?('percentile') ? latency_entry(slo, now) : availability_entry(slo, now)
      end

      def availability_entry(slo, now)
        budget = 1 - slo['objective']
        long = error_ratio(slo, now, *LONG)
        { 'name' => slo['name'],
          'objective' => slo['objective'],
          'window_days' => slo['window_days'],
          'sli' => long && (1 - long),
          'budget_remaining' => long && (1 - (long / budget)),
          'burn_rate_1h' => burn_rate(error_ratio(slo, now, *ONE_HOUR), budget),
          'burn_rate_6h' => burn_rate(error_ratio(slo, now, *SIX_HOURS), budget) }
      end

      def latency_entry(slo, now)
        value = @reader.percentile(
          namespace: slo.dig('sli', 'namespace'), metric: slo.dig('sli', 'metric'),
          dimensions: { 'ApiId' => @api_id }, percentile: slo['percentile'],
          from: now - (slo['window_days'] * DAY), to: now
        )
        { 'name' => slo['name'],
          'objective' => slo['objective'],
          'window_days' => slo['window_days'],
          'sli' => value,
          'budget_remaining' => nil,
          'burn_rate_1h' => nil,
          'burn_rate_6h' => nil }
      end

      def burn_rate(ratio, budget)
        ratio && (ratio / budget)
      end

      # nil when there were no requests in the window.
      def error_ratio(slo, now, seconds, period)
        total = read(slo, 'total', now, seconds, period)
        return nil unless total.positive?

        read(slo, 'bad', now, seconds, period).fdiv(total)
      end

      def read(slo, kind, now, seconds, period)
        sli = slo.fetch('sli')
        dimensions = sli.dig(kind, 'dimensions').transform_values { |value| value == '$STACK' ? @stack : value }
        @reader.sum(namespace: sli['namespace'], metric: sli['metric'], dimensions: dimensions,
                    from: now - seconds, to: now, period: period)
      end
    end
  end
end
