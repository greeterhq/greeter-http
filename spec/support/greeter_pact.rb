# frozen_string_literal: true

require 'ipaddr'
require 'json'
require 'logger'
require 'open3'
require 'socket'
require 'uri'
require 'pact'
require 'greeter_http'

# Provider-side Pact support for greeter-http (add-pact-provider-verification).
#
# Builds the provider under test: the real Rack app from the composition root,
# wired with an InMemoryGreetingCounter and the version-headers middleware
# (GreeterHttp::App.build adds it), and nothing that touches AWS. Provider
# states set up that in-memory counter. An unknown provider state raises, so
# the interaction fails instead of running against whatever state is left.
#
# Used by spec/pact/consumers/greeter_acceptance_spec.rb (broker pacts) and the
# local-fixture specs next to it.
module GreeterPact
  PROVIDER = 'greeter-http'
  ADA_KEY = '0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b'
  CONSUMER_VERSION_SELECTORS = [
    { mainBranch: true },
    { deployedOrReleased: true },
    { matchingBranch: true }
  ].freeze
  BROKER_URL_ERROR = 'PACT_BROKER_BASE_URL must be an https:// URL (http:// is allowed only for a loopback host)'

  # Holds the current counter and app. Every provider state resets it, so no
  # interaction sees greetings left by an earlier one.
  class Provider
    attr_reader :counter, :app

    def initialize
      reset!
    end

    def reset!
      @counter = GreeterHttp::Adapters::InMemoryGreetingCounter.new
      @app = GreeterHttp::App.build(greeting_counter: @counter)
    end

    # Records one greeting through the application use case, so the stored
    # idempotency record is exactly what a real request would have left.
    def greet(raw_name, idempotency_key:)
      service = Greeter::Core::Domain::GreetingService.new(clock: GreeterHttp::Adapters::SystemClock.new)
      GreeterHttp::Application::GreetAndCount
        .new(greeting_service: service, greeting_counter: @counter)
        .call(raw_name: raw_name, idempotency_key: idempotency_key)
    end

    # The Rack app handed to the verifier. It looks up the current app on each
    # request, because provider states replace it.
    def rack_app
      ->(env) { app.call(env) }
    end
  end

  # Rejects any provider state that was not registered, instead of the gem's
  # default of ignoring it. The rejection is a 400: the verifier fails the
  # interaction at once, where a 500 (an exception) makes it retry for about
  # two minutes first.
  class StrictStateServlet < Pact::Provider::ProviderStateServlet
    # WEBrick dispatches to do_<METHOD>; the names are fixed by its servlet API.
    def do_GET(request, response) # rubocop:disable Naming/MethodName
      reject_unknown_state(request, response) || super
    end

    def do_POST(request, response) # rubocop:disable Naming/MethodName
      reject_unknown_state(request, response) || super
    end

    private

    # @return [Boolean] true when the request named an unknown state and was
    #   answered here
    def reject_unknown_state(request, response)
      data = JSON.parse(request.body.to_s)
      return false unless data.is_a?(Hash) && data['action'] == 'setup'
      return false if @provider_setup_states.key?(data['state'])

      logger.error("greeter-http defines no provider state #{data['state'].inspect}")
      response.status = 400
      response.body = JSON.generate(error: 'unknown_provider_state')
      true
    rescue JSON::ParserError
      false # the gem's handler answers malformed bodies
    end
  end

  # The logger for broker verification (verify-pacts-on-every-main-run, SC8).
  # The pact gem hands its logger to the broker proxy, and rack-proxy calls
  # Net::HTTP#set_debug_output with it, so the full wire traffic, including the
  # forwarded Authorization header, is written with Logger#<<, which ignores
  # the level. greeter-http's Actions logs are public. This logger drops every
  # #<< write and keeps WARN, ERROR and FATAL messages.
  class QuietLogger < Logger
    def <<(_message)
      nil
    end
  end

  # The gem's provider-setup server with the strict servlet. It binds to
  # 127.0.0.1, the gem default.
  class StrictProviderServerRunner < Pact::Provider::ProviderServerRunner
    def initialize(**)
      super
      @state_servlet = StrictStateServlet.new(logger: @logger)
    end
  end

  module_function

  # Verification config for a directory of local pact files. Broker settings
  # are not used; callers clear PACT_* variables, which the gem reads first.
  #
  # @param wrap [#call, nil] takes the provider Rack app and returns the app to
  #   verify (lets a spec model a provider that changed its response).
  def local_config(pact_dir:, wrap: nil)
    opts = provider_opts(wrap: wrap).merge(pact_dir: pact_dir, log_level: :warn)
    Pact::Provider::PactConfig.new(:http, provider_name: PROVIDER, opts: opts)
  end

  # Verification config for the Pact Broker named by PACT_BROKER_BASE_URL.
  # Raises before anything starts if the URL is missing or unsafe.
  def broker_config
    check_broker_url!(ENV.fetch('PACT_BROKER_BASE_URL', ''))
    Pact::Provider::PactConfig.new(:http, provider_name: PROVIDER, opts: broker_opts)
  end

  # Options for http_pact_provider. Safe to build when the broker is not
  # configured (as when the default suite loads the file); the broker spec
  # checks the URL before verifying.
  def broker_opts
    url = ENV.fetch('PACT_BROKER_BASE_URL', '')
    check_broker_url!(url) unless url.empty?

    provider_opts.merge(
      log_level: :warn,
      logger: QuietLogger.new($stdout, level: :warn),
      consumer_version_selectors: CONSUMER_VERSION_SELECTORS,
      enable_pending: true,
      fail_if_no_pacts_found: true,
      publish_verification_results: false, # PACT_PUBLISH_VERIFICATION_RESULTS=true turns it on (CI on main)
      provider_version: ENV.fetch('PACT_PROVIDER_VERSION') { git('rev-parse', 'HEAD') },
      provider_version_branch: ENV.fetch('PACT_PROVIDER_BRANCH') { git('rev-parse', '--abbrev-ref', 'HEAD') }
    )
  end

  # @return [String] the URL, when it is https:// or http:// on a loopback host
  # @raise [ArgumentError] otherwise. The message never includes the URL, which
  #   could carry credentials.
  def check_broker_url!(url)
    uri = URI.parse(url.to_s)
    return url if uri.scheme == 'https' && !uri.host.to_s.empty?
    return url if uri.scheme == 'http' && loopback_host?(uri.hostname)

    raise ArgumentError, BROKER_URL_ERROR
  rescue URI::InvalidURIError
    raise ArgumentError, BROKER_URL_ERROR
  end

  def provider_opts(wrap: nil)
    provider = Provider.new
    runner = StrictProviderServerRunner.new(port: free_port, logger: Logger.new($stdout, level: :warn))
    register_states(runner, provider)
    app = provider.rack_app

    {
      app: wrap ? wrap.call(app) : app,
      http_port: free_port,
      pact_proxy_port: free_port,
      provider_setup_server: runner
    }
  end

  def register_states(runner, provider)
    runner.add_setup_state('no greetings for ada') { |_params| provider.reset! }
    runner.add_setup_state("ada has been greeted with key #{ADA_KEY}") do |_params|
      provider.reset!
      provider.greet('ada', idempotency_key: ADA_KEY)
    end
    runner.add_setup_state('any state') { |_params| provider.reset! }
  end

  def loopback_host?(host)
    return false if host.to_s.empty?
    return true if host == 'localhost'

    IPAddr.new(host).loopback?
  rescue IPAddr::InvalidAddressError
    false
  end

  def free_port
    server = TCPServer.new('127.0.0.1', 0)
    server.addr[1]
  ensure
    server&.close
  end

  def git(*)
    out, status = Open3.capture2('git', *, err: File::NULL)
    status.success? ? out.strip : nil
  rescue SystemCallError
    nil
  end
end
