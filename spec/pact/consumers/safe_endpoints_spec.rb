# frozen_string_literal: true

require 'spec_helper'
require 'yaml'
require 'pact/rspec'
require_relative '../pact_helper'

# Provider support is written in group 2; until then these examples fail with
# a NameError on GreeterPact (the expected red).
begin
  require_relative '../../support/greeter_pact'
rescue LoadError
  # Expected before the implementation exists.
end

# Red tests for add-pact-provider-verification (task 1.9, findings S10, S11).
RSpec.describe 'greeter-http pact endpoints' do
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

  def loopback?(address)
    address.ipv4_loopback? || address.ipv6_loopback?
  end

  def listener_addresses(runner)
    server = runner.instance_variable_get(:@server)
    raise "#{runner.class} has no running server" if server.nil?

    server.listeners.map(&:local_address)
  end

  it 'binds the provider-setup and broker proxy servers to loopback only',
     requirement: 'pact-verification-uses-only-safe-endpoints',
     scenario: 'verifier-servers-bind-to-loopback' do
    # A broker URL is needed for the proxy server to exist. Starting the
    # servers makes no broker request; only a proxied request would.
    ENV['PACT_BROKER_BASE_URL'] = 'https://broker.invalid'
    config = GreeterPact.broker_config
    runners = [config.provider_setup_server, config.instance_variable_get(:@pact_proxy_server)]

    expect(runners).to all(be_truthy)
    config.start_servers
    begin
      runners.each do |runner|
        addresses = listener_addresses(runner)
        expect(addresses).not_to be_empty
        expect(addresses).to all(satisfy { |address| loopback?(address) })
      end
    ensure
      config.stop_servers
    end
  end

  describe 'broker URL scheme' do
    let(:cd_jobs) do
      path = File.expand_path('../../../.github/workflows/cd.yml', __dir__)
      YAML.safe_load_file(path, aliases: true).fetch('jobs')
    end

    it 'refuses a non-loopback http:// broker URL and accepts https:// and loopback http://',
       requirement: 'pact-verification-uses-only-safe-endpoints',
       scenario: 'broker-url-must-use-https' do
      %w[http://broker.example.com http://10.0.0.5:9292 ftp://broker.example.com].each do |url|
        expect { GreeterPact.check_broker_url!(url) }.to raise_error(ArgumentError)
      end
      %w[https://broker.example.com http://localhost:9292 http://127.0.0.1:9292 http://[::1]:9292].each do |url|
        expect(GreeterPact.check_broker_url!(url)).to eq(url)
      end

      # Verification refuses before any server starts or broker call is made.
      ENV['PACT_BROKER_BASE_URL'] = 'http://broker.example.com'
      expect { GreeterPact.broker_config }.to raise_error(ArgumentError)

      # Every CD job that runs pact-cli checks the scheme in an earlier step.
      pact_jobs = cd_jobs.select do |_, job|
        job.fetch('steps', []).any? do |s|
          s['run'].to_s.include?('pactfoundation/pact-cli')
        end
      end
      expect(pact_jobs.keys).to include('can-i-deploy-stage', 'can-i-deploy-prod', 'record-stage', 'record-prod',
                                        'record-restore')
      pact_jobs.each do |name, job|
        script = job.fetch('steps').filter_map { |s| s['run'] }.join("\n")
        before_cli = script[0...script.index('pactfoundation/pact-cli')]

        expect(before_cli).to include('PACT_BROKER_BASE_URL'), "#{name} does not check the broker URL before pact-cli"
        expect(before_cli).to include('https://'), "#{name} does not check for https:// before pact-cli"
        expect(before_cli).to match(/\bexit 1\b/), "#{name} does not stop on a bad broker URL"
      end
    end
  end
end
