# frozen_string_literal: true

require 'spec_helper'
require 'net/http'
require 'stringio'
require 'webrick'
require 'pact/rspec'
require_relative '../pact_helper'
require_relative '../../support/greeter_pact'

# Red test for verify-pacts-on-every-main-run (SC8).
#
# Run 46309071802's public log shows DEBUG lines and Net::HTTP wire output from
# the broker proxy, including the forwarded Authorization header (masked by
# GitHub only because the token is a registered secret). rack-proxy calls
# set_debug_output(logger) whenever it has a logger, and pact's broker proxy
# always gives it one, so the wire output is written with Logger#<<, which
# ignores the log level.
#
# This proxies one request to a loopback fake broker through the verifier's
# broker proxy and checks what reached stdout.
RSpec.describe 'greeter-http broker verification logging' do
  let(:fake_token) { 'sc8-fake-broker-credential-0123456789' }

  around do |example|
    saved = ENV.select { |key, _| key.start_with?('PACT_') }
    saved.each_key { |key| ENV.delete(key) }
    begin
      example.run
    ensure
      ENV.keys.grep(/\APACT_/).each { |key| ENV.delete(key) }
      saved.each { |key, value| ENV[key] = value }
    end
  end

  # A broker on 127.0.0.1 that answers every GET with an empty HAL document and
  # counts the requests it received.
  def with_fake_broker
    hits = []
    broker = WEBrick::HTTPServer.new(BindAddress: '127.0.0.1', Port: 0,
                                     Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
    broker.mount_proc('/') do |request, response|
      hits << request.path
      response['Content-Type'] = 'application/hal+json'
      response.body = '{}'
    end
    thread = Thread.new { broker.start }
    yield "http://127.0.0.1:#{broker.config[:Port]}", hits
  ensure
    broker&.shutdown
    thread&.join
  end

  # Builds the broker config with $stdout captured, so every logger the pact gem
  # creates while building and running it writes into the returned string.
  def capture_stdout
    original = $stdout
    $stdout = StringIO.new
    yield
    $stdout.string
  ensure
    $stdout = original
  end

  def proxy_get(config, path)
    proxy = config.instance_variable_get(:@pact_proxy_server)
    uri = URI("#{proxy.proxy_url}#{path}")
    request = Net::HTTP::Get.new(uri)
    request['Authorization'] = "Bearer #{fake_token}"
    Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
  end

  it 'runs at warn and writes no DEBUG or HTTP wire lines while proxying the broker',
     :aggregate_failures,
     requirement: 'broker-verification-logs-no-http-wire-output',
     scenario: 'broker-verification-runs-at-warn' do
    expect(%i[warn error off]).to include(GreeterPact.broker_opts[:log_level]),
                                  "broker_opts[:log_level] is #{GreeterPact.broker_opts[:log_level].inspect}"

    status = nil
    hits = nil
    output = with_fake_broker do |url, broker_hits|
      hits = broker_hits
      ENV['PACT_BROKER_BASE_URL'] = url
      capture_stdout do
        config = GreeterPact.broker_config
        config.start_servers
        begin
          status = proxy_get(config, '/').code
        ensure
          config.stop_servers
        end
      end
    end

    expect([status, hits]).to eq(['200', ['/']]), 'the request did not reach the fake broker through the proxy'
    wire = output.lines.grep(/\A(<-|->) |\Aopening connection|\Areading \d+ bytes|\AConn /)
    expect(wire).to be_empty, "Net::HTTP wire output reached stdout:\n#{wire.first(5).join}"
    expect(output.lines.grep(/ DEBUG -- /)).to be_empty, 'DEBUG log lines reached stdout'
    expect(output).not_to include(fake_token)
  end
end
