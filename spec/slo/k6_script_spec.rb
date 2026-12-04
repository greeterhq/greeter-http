# frozen_string_literal: true

require 'spec_helper'

# Red tests for the add-slos change (capabilities: slo-load-gate, slo-definitions
# and synthetic-traffic).
#
# A static check of perf/k6/slo.js: k6 is not run here. The script has to take
# its thresholds from perf/k6/slos.json, so none of the objective numbers appear
# in it.
RSpec.describe 'perf/k6/slo.js' do
  let(:path) { File.expand_path('../../perf/k6/slo.js', __dir__) }

  def script
    expect(File).to exist(path), 'perf/k6/slo.js does not exist yet'
    File.read(path)
  end

  it 'loads its thresholds from slos.json with JSON.parse and holds none of the numbers',
     requirement: 'k6-reads-an-export-of-docs-slos-yaml-and-greeter-docs-reads-the-file',
     scenario: 'k6-thresholds-come-from-the-export' do
    text = script

    expect(text).to match(%r{JSON\.parse\(\s*open\(\s*['"]\./slos\.json['"]\s*\)\s*\)})
    expect(text).not_to match(/\b300\b|0\.001|0\.999/)
    expect(text).not_to match(/yaml/i)
  end

  it 'fails the run when the p95 of expected responses in the measured phase reaches the objective',
     requirement: 'the-k6-script-enforces-both-slos',
     scenario: 'latency-at-or-above-the-objective-breaches-the-threshold' do
    text = script

    expect(text).to match(/http_req_duration\{[^}]*phase:measure[^}]*\}/)
    expect(text).to match(/http_req_duration\{[^}]*expected_response:true[^}]*\}/)
    expect(text).to include('p(95)<')
  end

  it 'fails the run when the 5xx rate in the measured phase exceeds the budget',
     requirement: 'the-k6-script-enforces-both-slos',
     scenario: 'a-5xx-response-breaches-the-availability-threshold' do
    text = script

    expect(text).to include('server_errors{phase:measure}')
    expect(text).to include('rate<=')
    expect(text).to match(/new Rate\(\s*['"]server_errors['"]\s*\)/)
  end

  it 'treats every status from 200 to 499 as expected',
     requirement: 'the-k6-script-enforces-both-slos',
     scenario: 'responses-in-the-4xx-range-are-not-failures' do
    expect(script).to match(/expectedStatuses\(\s*\{\s*min:\s*200,\s*max:\s*499\s*\}\s*\)/)
  end

  it 'arrives at a constant rate of at most 10 per second for 60 seconds',
     requirement: 'the-k6-load-is-bounded-and-its-warm-up-is-not-measured',
     scenario: 'load-stays-below-the-route-throttle' do
    text = script
    measure = text[/measure:\s*\{.*?\n\s{2,4}\}/m].to_s

    expect(measure).to include('constant-arrival-rate')
    expect(measure[/rate:\s*(\d+)/, 1].to_i).to be_between(1, 10)
    expect(measure).to match(/duration:\s*['"]60s['"]/)
  end

  it 'tags warm-up requests differently and selects only the measured phase in its thresholds',
     requirement: 'the-k6-load-is-bounded-and-its-warm-up-is-not-measured',
     scenario: 'warm-up-is-excluded' do
    text = script

    expect(text).to match(/phase:\s*['"]warmup['"]/)
    expect(text).to match(/phase:\s*['"]measure['"]/)
    expect(text.scan(/\{[^}]*phase:warmup[^}]*\}/)).to be_empty
  end

  it 'sets a fresh Idempotency-Key on each request',
     requirement: 'the-k6-load-is-bounded-and-its-warm-up-is-not-measured',
     scenario: 'every-request-has-a-fresh-idempotency-key' do
    text = script

    expect(text).to include('Idempotency-Key')
    expect(text).to match(/uuidv4|randomUUID|__VU.*__ITER|__ITER.*__VU/m)
  end

  it 'sends X-Greeter-Synthetic: true, so k6 counts the request and the SLI does not',
     requirement: 'synthetic-traffic-is-excluded-from-the-sli-but-included-in-the-k6-thresholds',
     scenario: 'k6-requests-are-counted-by-k6-and-not-by-the-sli' do
    text = script

    expect(text).to match(/['"]X-Greeter-Synthetic['"]:\s*['"]true['"]/)
    expect(text).to include('http_req_duration{')
  end

  it 'passes the synthetic headers to every request it sends, in the warm-up and in the measured phase',
     requirement: 'repository-tools-mark-deployed-stage-traffic-as-synthetic',
     scenario: 'the-k6-slo-script-marks-every-request' do
    text = script
    calls = text.scan(/http\.(?:get|post|put|patch|del|request)\([^;]*\)/m)

    expect(calls).not_to be_empty
    expect(calls).to all(match(/params|headers/))
    expect(text.scan(/['"]X-Greeter-Synthetic['"]/).size).to eq(1)
  end
end
