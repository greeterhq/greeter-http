# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'securerandom'
require 'rack'
require 'aws-sdk-dynamodb'

# Red tests for the add-security-headers change (capability: security-headers).
#
# Every example carries `requirement:` and `scenario:` metadata whose values are
# the slugs of the OpenSpec requirement and scenario headings (lowercase,
# non-alphanumerics -> "-", repeats squeezed, ends stripped). Each OpenSpec
# scenario maps to exactly one example.
#
# Nine examples drive the composed Rack app (App.build), so they prove the
# middleware is wired in the composition root; before it exists they fail on an
# expectation (the header is nil). The inner-application example constructs
# GreeterHttp::Adapters::SecurityHeaders directly and fails red with NameError
# until the middleware exists.
RSpec.describe 'security headers' do
  let(:counter) { GreeterHttp::Adapters::InMemoryGreetingCounter.new }
  let(:app) { GreeterHttp::App.build(greeting_counter: counter) }
  let(:request) { Rack::MockRequest.new(app) }

  # The exact names and values from the spec, written out by hand.
  def expected_security_headers
    { 'x-content-type-options' => 'nosniff',
      'strict-transport-security' => 'max-age=31536000; includeSubDomains',
      'cross-origin-resource-policy' => 'same-origin' }
  end

  def post_greeting(name: 'alice bonsu', key: SecureRandom.uuid, body: nil)
    env = { 'CONTENT_TYPE' => 'application/json',
            input: body || JSON.generate('name' => name) }
    env['HTTP_IDEMPOTENCY_KEY'] = key if key
    request.post('/greetings', env)
  end

  def expect_security_headers(response)
    expected_security_headers.each do |name, value|
      actual = response.get_header(name)
      expect(actual).to eq(value), "expected #{name}: #{value}, got #{actual.inspect}"
    end
  end

  describe 'successful greetings' do
    it 'carries all three headers on a 201',
       requirement: 'successful-greetings-carry-security-headers',
       scenario: 'created-greeting-carries-all-three-headers' do
      response = post_greeting

      expect(response.status).to eq(201)
      expect_security_headers(response)
    end

    it 'carries all three headers on a 200 replay with the same values as the 201',
       requirement: 'successful-greetings-carry-security-headers',
       scenario: 'replayed-greeting-carries-all-three-headers' do
      key = SecureRandom.uuid
      created = post_greeting(key: key)
      replayed = post_greeting(key: key)

      expect(created.status).to eq(201)
      expect(replayed.status).to eq(200)
      expect_security_headers(replayed)
      expected_security_headers.each_key do |name|
        expect(replayed.get_header(name)).to eq(created.get_header(name))
      end
    end
  end

  describe 'rejected requests' do
    it 'carry all three headers on a 400 for malformed JSON and for a missing key',
       requirement: 'rejected-requests-carry-security-headers',
       scenario: 'malformed-or-missing-key-request-carries-all-three-headers' do
      malformed = post_greeting(body: '{not json')
      missing_key = post_greeting(key: nil)

      expect([malformed.status, missing_key.status]).to eq([400, 400])
      expect_security_headers(malformed)
      expect_security_headers(missing_key)
    end

    it 'carry all three headers on a 409 when a key is reused with a different name',
       requirement: 'rejected-requests-carry-security-headers',
       scenario: 'key-reuse-carries-all-three-headers' do
      key = SecureRandom.uuid
      post_greeting(name: 'alice bonsu', key: key)
      response = post_greeting(name: 'carol kay', key: key)

      expect(response.status).to eq(409)
      expect_security_headers(response)
    end

    it 'carry all three headers on a 413 for an oversized body',
       requirement: 'rejected-requests-carry-security-headers',
       scenario: 'oversized-body-carries-all-three-headers' do
      response = post_greeting(name: 'a' * (64 * 1024))

      expect(response.status).to eq(413)
      expect_security_headers(response)
    end

    it 'carry all three headers on a 422 for an invalid name',
       requirement: 'rejected-requests-carry-security-headers',
       scenario: 'invalid-name-carries-all-three-headers' do
      response = post_greeting(name: '')

      expect(response.status).to eq(422)
      expect(JSON.parse(response.body)['error']).to eq('invalid_name')
      expect_security_headers(response)
    end

    it 'carry all three headers on a 404 for an unrouted path',
       requirement: 'rejected-requests-carry-security-headers',
       scenario: 'unrouted-path-carries-all-three-headers' do
      response = request.get('/nope')

      expect(response.status).to eq(404)
      expect_security_headers(response)
    end
  end

  describe 'storage failures' do
    let(:counter) do
      instance_double(GreeterHttp::Adapters::InMemoryGreetingCounter).tap do |c|
        allow(c).to receive(:increment).and_raise(
          Aws::DynamoDB::Errors::ServiceError.new(nil, 'throughput exceeded')
        )
      end
    end

    it 'carry all three headers on a 503 and keep Retry-After',
       requirement: 'storage-failures-carry-security-headers',
       scenario: 'storage-unavailable-carries-all-three-headers' do
      response = post_greeting

      expect(response.status).to eq(503)
      expect(response.get_header('retry-after')).not_to be_nil
      expect_security_headers(response)
    end
  end

  describe 'unexpected errors' do
    let(:counter) do
      instance_double(GreeterHttp::Adapters::InMemoryGreetingCounter).tap do |c|
        allow(c).to receive(:increment).and_raise(RuntimeError, 'boom')
      end
    end

    it 'carry all three headers on a 500',
       requirement: 'unexpected-errors-carry-security-headers',
       scenario: 'unexpected-exception-carries-all-three-headers' do
      response = post_greeting

      expect(response.status).to eq(500)
      expect(JSON.parse(response.body)['error']).to eq('internal_error')
      expect_security_headers(response)
    end
  end

  describe 'header values are fixed by the build' do
    # Reads the raw header hash the middleware returns, not a Rack::MockResponse:
    # the mock response normalises keys to lower case and would hide a duplicate
    # that differs only in letter case.
    it 'replaces a different value set by the inner app, in any case, without a duplicate',
       requirement: 'security-header-values-are-fixed-by-the-build',
       scenario: 'inner-application-value-is-replaced-without-a-duplicate' do
      inner = lambda do |_env|
        [200,
         { 'X-Content-Type-Options' => 'sniff',
           'Strict-TRANSPORT-Security' => 'max-age=0',
           'cross-origin-resource-policy' => 'cross-origin',
           'x-unrelated' => 'kept' },
         ['ok']]
      end
      wrapped = GreeterHttp::Adapters::SecurityHeaders.new(app: inner)

      _status, headers, = wrapped.call(Rack::MockRequest.env_for('/'))

      expected_security_headers.each do |name, value|
        ours = headers.select { |key, _| key.to_s.downcase == name }
        expect(ours.values).to eq([value]), "expected #{name} once with #{value}, got #{ours.inspect}"
      end
      expect(headers['x-unrelated']).to eq('kept')
    end
  end
end
