# frozen_string_literal: true

require 'greeter/core'

module GreeterHttp
  module Adapters
    # What RackApp reports to the Telemetry port for one request: the
    # greeting.create span and the Requests and Duration metrics. A telemetry
    # failure never changes the response.
    class RequestTelemetry
      # Outcomes that are the service's fault: the span is marked as an error.
      SERVER_OUTCOMES = %w[unavailable internal_error].freeze

      # @param telemetry [Ports::Telemetry]
      def initialize(telemetry)
        @telemetry = telemetry
      end

      # Runs the block (which handles the greeting and returns the response)
      # inside the greeting.create span and returns the response. When the span
      # cannot be started the block still runs, and when telemetry fails after
      # the block ran, the response already computed is returned.
      #
      # @param ctx [Hash] per-request context filled in by the block:
      #   :outcome, :name_hash, :synthetic
      def traced_greeting(ctx)
        response = nil
        @telemetry.in_span('greeting.create') do |span|
          response = yield
          annotate(span, ctx)
        end
        response
      rescue StandardError
        response || yield
      end

      # Requests (count) and Duration (ms), dimensioned by Synthetic and by the
      # response class. Each call is isolated so a failing backend cannot affect
      # the response.
      def emit_metrics(ctx, status, duration_ms)
        attributes = { 'Synthetic' => ctx[:synthetic].to_s, 'Outcome' => metric_outcome(status) }
        safely { @telemetry.count('Requests', attributes: attributes) }
        safely { @telemetry.record('Duration', value: duration_ms, attributes: attributes) }
      end

      private

      def annotate(span, ctx)
        span.set('outcome', ctx[:outcome])
        span.set('greeter_core_version', Greeter::Core::VERSION)
        span.set('name_hash', ctx[:name_hash]) if ctx[:name_hash]
        span.set('synthetic', ctx[:synthetic])
        span.record_error(ctx[:outcome]) if SERVER_OUTCOMES.include?(ctx[:outcome])
      end

      def metric_outcome(status)
        case status
        when 201 then 'created'
        when 200 then 'replayed'
        when 400..499 then 'client_error'
        else 'server_error'
        end
      end

      def safely
        yield
      rescue StandardError
        nil
      end
    end
  end
end
