# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'stringio'
require 'fileutils'
require 'tmpdir'

# Red tests for the adopt-terraform change (capability: terraform-cutover).
#
# bin/availability-watch BASE_URL MAX_SECONDS OUT_TXT (design.md D9). Loading
# the script defines AvailabilityWatch without running it.
# AvailabilityWatch.run(base_url, max_seconds, out_path, http:, clock:, sleeper:, io:)
# returns the exit status and takes its HTTP client, clock and sleeper, so the
# examples run in milliseconds and send nothing over the network:
#
#   http.post(url, body, headers) -> [status, response_headers] or raises
#   clock.now                     -> Time
#   sleeper.call(seconds)

# Answers each probe with the next response; an exception class is raised.
class AvailabilityWatchSpecHttp
  attr_reader :requests

  def initialize(responses)
    @responses = responses.dup
    @requests = []
  end

  def post(url, body, headers)
    @requests << { url: url, body: body, headers: headers }
    response = @responses.shift || raise('more probes than responses')
    raise response, 'connection refused' if response.is_a?(Class)

    response
  end
end

class AvailabilityWatchSpecClock
  attr_reader :now

  def initialize(now) = @now = now
  def advance(seconds) = @now += seconds
end

RSpec.describe 'bin/availability-watch' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'availability-watch') }
  let(:base_url) { 'https://example-api.execute-api.eu-west-2.amazonaws.com' }
  let(:ok) { [400, { 'x-greeter-version' => '0.5.32' }] }
  let(:clock) { AvailabilityWatchSpecClock.new(Time.utc(2026, 12, 20, 10, 0, 0)) }
  let(:sleeper) { ->(seconds) { clock.advance(seconds) } }
  let(:io) { StringIO.new }
  let(:dir) { Dir.mktmpdir }
  let(:out) { File.join(dir, 'watch.txt') }

  after { FileUtils.remove_entry(dir) }

  def load_script
    expect(File.exist?(script)).to be(true), 'bin/availability-watch is missing'
    load script
  end

  def watch(http, max_seconds, url: base_url, sleeper: self.sleeper)
    load_script
    AvailabilityWatch.run(url, max_seconds, out, http: http, clock: clock, sleeper: sleeper, io: io)
  end

  def lines = File.readlines(out, chomp: true)

  def header(request, name)
    request[:headers].find { |key, _value| key.to_s.casecmp?(name) }&.last
  end

  it 'probes POST /greetings with a malformed synthetic body',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'each-probe-is-a-synthetic-malformed-request' do
    http = AvailabilityWatchSpecHttp.new([ok])
    watch(http, 5)

    expect(http.requests.size).to eq(1)
    request = http.requests.first
    expect(request[:url].to_s).to eq("#{base_url}/greetings")
    expect { JSON.parse(request[:body]) }.to raise_error(JSON::ParserError)
    expect(header(request, 'Idempotency-Key').to_s).not_to be_empty
    expect(header(request, 'X-Greeter-Synthetic')).to eq('true')
  end

  it 'records each probe with its UTC time, status and version',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'each-probe-is-recorded' do
    http = AvailabilityWatchSpecHttp.new([ok, [503, {}], Errno::ECONNREFUSED])
    watch(http, 15)

    expect(lines).to eq(['2026-12-20T10:00:00Z 400 0.5.32', '2026-12-20T10:00:05Z 503 -',
                         '2026-12-20T10:00:10Z error -'])
    expect(io.string).to include('availability: 1 ok, 2 failed')
  end

  it 'records a malformed version as invalid and writes none of it',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'a-hostile-version-header-is-not-written-raw' do
    hostile = ["0.5.32\e[31m", "0.5.32\nINJECTED 400 0.5.32", "#{'1' * 40}.0.0", 'latest']
    http = AvailabilityWatchSpecHttp.new(hostile.map { |value| [400, { 'x-greeter-version' => value }] })
    watch(http, 20)

    expect(lines.size).to eq(4)
    expect(lines).to all(end_with(' 400 invalid'))
    written = File.read(out) + io.string
    expect(written).not_to include("\e")
    expect(written).not_to include('INJECTED')
    expect(written).not_to include('latest')
    expect(written).not_to include('1' * 40)
    expect(io.string).to include('availability: 0 ok, 4 failed')
  end

  it 'counts a 400 without x-greeter-version as failed',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'a-400-without-the-version-header-is-not-ok' do
    watch(AvailabilityWatchSpecHttp.new([[400, {}]]), 5)

    expect(lines).to eq(['2026-12-20T10:00:00Z 400 -'])
    expect(io.string).to include('availability: 0 ok, 1 failed')
  end

  it 'prints the summary with the longest gap when max-seconds elapses',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'the-summary-is-printed-at-timeout' do
    http = AvailabilityWatchSpecHttp.new([ok, [503, {}], [502, {}], ok])
    status = watch(http, 20)

    expect(http.requests.size).to eq(4)
    expect(io.string).to include('availability: 2 ok, 2 failed, longest gap 15s')
    expect(status).to eq(0)
  end

  it 'stops on SIGINT, prints the summary and restores the previous handler',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'the-summary-is-printed-on-ctrl-c' do
    original = Signal.trap('INT', 'DEFAULT')
    Signal.trap('INT', original)
    calls = 0
    interrupting = lambda do |seconds|
      clock.advance(seconds)
      calls += 1
      return unless calls == 2

      Process.kill('INT', Process.pid)
      sleep 0.2
    end
    http = AvailabilityWatchSpecHttp.new([ok, ok, ok, ok])

    status = watch(http, 3600, sleeper: interrupting)

    expect(http.requests.size).to eq(2)
    expect(io.string).to include('availability: 2 ok, 0 failed, longest gap')
    expect(status).to eq(0)
    expect(Signal.trap('INT', original)).to eq(original)
  end

  it 'rejects a base URL that is not https before probing',
     requirement: 'an-availability-watch-records-the-service-during-cutover',
     scenario: 'a-base-url-that-is-not-https-is-rejected' do
    http = AvailabilityWatchSpecHttp.new([ok])

    ['http://example-api.execute-api.eu-west-2.amazonaws.com', 'ftp://example', 'example.com'].each do |url|
      expect(watch(http, 5, url: url)).not_to eq(0), "#{url} was accepted"
    end
    expect(http.requests).to eq([])
  end
end
