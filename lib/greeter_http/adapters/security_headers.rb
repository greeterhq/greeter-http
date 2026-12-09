# frozen_string_literal: true

module GreeterHttp
  module Adapters
    # Rack middleware that stamps every response with three fixed security
    # headers, so a scanner or browser sees the same hardening on every path:
    #
    #   x-content-type-options        nosniff
    #   strict-transport-security     max-age=31536000; includeSubDomains
    #   cross-origin-resource-policy  same-origin
    #
    # The values are literals. The request env is never read, so request input
    # can never influence them, and there is no way to configure them. Any value
    # the wrapped app set for these headers, in any letter case, is dropped
    # before ours is added, so each header appears exactly once. Exceptions from
    # the wrapped app are deliberately not rescued here.
    class SecurityHeaders
      HEADERS = {
        'x-content-type-options' => 'nosniff',
        'strict-transport-security' => 'max-age=31536000; includeSubDomains',
        'cross-origin-resource-policy' => 'same-origin'
      }.freeze

      # @param app [#call] the wrapped Rack app
      def initialize(app:)
        @app = app
      end

      # The wrapped Rack app.
      attr_reader :app

      def call(env)
        status, headers, body = @app.call(env)
        [status, stamp(headers), body]
      end

      private

      # Copy the headers, dropping any existing case-variant of ours, then add
      # the fixed values.
      def stamp(headers)
        copy = {}
        (headers || {}).each do |key, value|
          copy[key] = value unless HEADERS.key?(key.to_s.downcase)
        end
        copy.merge(HEADERS)
      end
    end
  end
end
