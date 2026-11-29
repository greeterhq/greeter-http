# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'aws-sdk-dynamodb'
require 'pact/rspec'
require_relative '../pact_helper'

# The provider support (app wiring, provider states, broker options) is written
# in group 2 of add-pact-provider-verification. Until then these examples fail
# with a NameError on GreeterPact, which is the expected red.
begin
  require_relative '../../support/greeter_pact'
rescue LoadError
  # Expected before the implementation exists.
end

# Red tests for add-pact-provider-verification (tasks 1.3 and 1.4).
#
# Each example verifies a committed pact fixture (spec/fixtures/pact/<case>/)
# against the real Rack app, with the same provider states the broker run
# uses. PACT_* variables are removed for each example so a CI job that has
# broker settings still verifies the local fixture, never the broker.
RSpec.describe 'greeter-http provider verification against local pacts' do
  let(:fixtures_dir) { File.expand_path('../../fixtures/pact', __dir__) }
  let(:verification_error) { Pact::Provider::BaseVerifier::VerificationError }

  around do |example|
    saved = ENV.select { |key, _| key.start_with?('PACT_') }
    saved.each_key { |key| ENV.delete(key) }
    begin
      example.run
    ensure
      saved.each { |key, value| ENV[key] = value }
    end
  end

  def verify(fixture, wrap: nil)
    GreeterPact.local_config(pact_dir: File.join(fixtures_dir, fixture), wrap: wrap).new_verifier.verify!
  end

  # A Rack middleware factory that rewrites the JSON body of 2xx responses, so
  # an example can model a provider that changed a field.
  def rewrite_body(&change)
    lambda do |app|
      lambda do |env|
        status, headers, body = app.call(env)
        next [status, headers, body] unless (200..299).cover?(status)

        chunks = body.map { |chunk| chunk }
        body.close if body.respond_to?(:close)
        rewritten = JSON.generate(change.call(JSON.parse(chunks.join)))
        headers = headers.reject { |key, _| key.casecmp?('content-length') }
        [status, headers, [rewritten]]
      end
    end
  end

  describe 'verifying consumer pacts' do
    it 'passes when the response matches the consumer contract',
       requirement: 'verify-consumer-pacts-against-the-real-rack-app',
       scenario: 'response-matches-the-consumer-contract' do
      expect { verify('matching') }.not_to raise_error
    end

    it 'replays the stored greeting for the seeded key',
       requirement: 'verify-consumer-pacts-against-the-real-rack-app',
       scenario: 'replay-state-returns-the-stored-greeting' do
      expect { verify('replay') }.not_to raise_error
    end

    # The fixture's response would match an empty counter, so verification can
    # only fail here if an unknown state is rejected rather than ignored.
    it 'fails for a provider state greeter-http does not define',
       requirement: 'verify-consumer-pacts-against-the-real-rack-app',
       scenario: 'provider-state-is-not-defined' do
      expect { verify('undefined_state') }.to raise_error(verification_error)
    end
  end

  describe 'breaking changes to the response body' do
    it 'fails when count is renamed',
       requirement: 'detect-breaking-changes-to-the-response-body',
       scenario: 'count-renamed' do
      renamed = rewrite_body { |json| json.merge('total' => json.delete('count')) }

      expect { verify('matching', wrap: renamed) }.to raise_error(verification_error)
    end

    it 'fails when count is returned as a string',
       requirement: 'detect-breaking-changes-to-the-response-body',
       scenario: 'count-retyped' do
      retyped = rewrite_body { |json| json.merge('count' => json.fetch('count').to_s) }

      expect { verify('matching', wrap: retyped) }.to raise_error(verification_error)
    end
  end

  describe 'isolation from AWS' do
    around do |example|
      keys = ENV.keys.grep(/\A(AWS_|GREETER_TABLE_NAME\z|GREETER_DYNAMODB_ENDPOINT\z|GREETER_BACKEND\z)/)
      saved = keys.to_h { |key| [key, ENV.delete(key)] }
      begin
        example.run
      ensure
        saved.each { |key, value| ENV[key] = value }
      end
    end

    it 'verifies without AWS settings and never builds an AWS client',
       requirement: 'verification-touches-no-aws-service',
       scenario: 'no-aws-credentials-or-endpoint' do
      allow(Aws::DynamoDB::Client).to receive(:new).and_raise('provider verification must not build an AWS client')

      expect { verify('matching') }.not_to raise_error
      expect(Aws::DynamoDB::Client).not_to have_received(:new)
    end
  end
end
