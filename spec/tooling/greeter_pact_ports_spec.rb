# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require_relative '../support/greeter_pact'

# Red tests for the harden-http-ci-before-wave-2 change (capability:
# pact-provider-verification). Local Pact verification picks three distinct
# ports and retries startup when a port is already in use. The retry cases use
# fake verifiers, so no real socket is opened and no port race is needed.
RSpec.describe 'GreeterPact local verification startup' do
  def picker_returning(*ports)
    queue = ports.dup
    -> { queue.shift || raise('port picker exhausted') }
  end

  # A LocalVerification whose each attempt builds a config with a fake verifier.
  # An outcome that is an Exception is raised by #verify!; anything else passes.
  # Returns the verification and the list of outcomes that were attempted.
  def build_verification(outcomes, attempts: 3)
    tried = []
    verification = GreeterPact::LocalVerification.new(attempts: attempts) do
      outcome = outcomes.shift
      tried << outcome
      verifier = instance_double(Pact::Provider::HttpVerifier)
      allow(verifier).to receive(:verify!) { raise outcome if outcome.is_a?(Exception) }
      instance_double(Pact::Provider::PactConfig::Http, new_verifier: verifier)
    end
    [verification, tried]
  end

  it 'gives the setup server, http_port and pact_proxy_port three different ports',
     :aggregate_failures,
     requirement: 'local-pact-verification-starts-on-three-distinct-free-ports',
     scenario: 'the-three-ports-are-distinct' do
    opts = GreeterPact.provider_opts(port_picker: picker_returning(4001, 4001, 4002, 4003))
    setup_port = opts[:provider_setup_server].instance_variable_get(:@port)

    expect([setup_port, opts[:http_port], opts[:pact_proxy_port]]).to eq([4001, 4002, 4003])
  end

  it 'retries with a new attempt after Errno::EADDRINUSE and then passes',
     :aggregate_failures,
     requirement: 'local-pact-verification-starts-on-three-distinct-free-ports',
     scenario: 'a-port-in-use-is-retried' do
    verification, tried = build_verification([Errno::EADDRINUSE.new, :ok])

    expect { verification.new_verifier.verify! }.to output(/attempt 1 of 3/).to_stderr
    expect(tried.size).to eq(2)
  end

  it 'makes exactly three attempts and then raises Errno::EADDRINUSE',
     :aggregate_failures,
     requirement: 'local-pact-verification-starts-on-three-distinct-free-ports',
     scenario: 'startup-gives-up-after-three-attempts' do
    outcomes = Array.new(3) { Errno::EADDRINUSE.new } + [:ok]
    verification, tried = build_verification(outcomes)

    expect do
      expect { verification.new_verifier.verify! }.to raise_error(Errno::EADDRINUSE)
    end.to output(/attempt 2 of 3/).to_stderr
    expect(tried.size).to eq(3)
  end

  it 'does not retry an error other than Errno::EADDRINUSE',
     :aggregate_failures,
     requirement: 'local-pact-verification-starts-on-three-distinct-free-ports',
     scenario: 'other-startup-errors-are-not-retried' do
    verification, tried = build_verification([RuntimeError.new('boom'), :ok])

    expect { verification.new_verifier.verify! }.to raise_error(RuntimeError, 'boom')
    expect(tried.size).to eq(1)
  end

  # Security review finding S5: the picker must stay on loopback.
  it 'probes free ports on 127.0.0.1 only' do
    allow(TCPServer).to receive(:new).and_call_original

    GreeterPact.free_port

    expect(TCPServer).to have_received(:new).with('127.0.0.1', 0)
  end

  # Security review finding S5: a retry log line is fixed text, with the attempt
  # number only, and carries nothing from the exception message.
  it 'logs one fixed line per retry without the exception message' do
    verification, = build_verification([Errno::EADDRINUSE.new('SECRET-token-123'), :ok])

    expect { verification.new_verifier.verify! }
      .to output("greeter-pact: a port was in use, retrying (attempt 1 of 3)\n").to_stderr
  end
end
