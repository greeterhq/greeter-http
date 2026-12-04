# frozen_string_literal: true

require 'spec_helper'
require 'open3'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# bin/cold-start-gate BEFORE AFTER compares the "init mean" of two
# perf/cloudwatch_init_duration.rb reports. The fixtures are real report text:
# before-dev.txt is the 7-day baseline of greeter-http-dev (91 cold starts,
# mean 670.1 ms). The within fixture sits exactly on the gate (670.1 + 50 =
# 720.1), so the comparison must not fail on floating-point noise.
RSpec.describe 'bin/cold-start-gate' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(root, 'bin', 'cold-start-gate') }
  let(:fixtures) { File.join(root, 'spec', 'fixtures', 'cold_start') }
  let(:before_report) { File.join(fixtures, 'before-dev.txt') }

  def run_gate(before, after)
    expect(File.executable?(script)).to be(true), 'bin/cold-start-gate is missing or not executable'
    stdout, stderr, status = Open3.capture3(script, before, after)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr }
  end

  def fixture(name)
    File.join(fixtures, name)
  end

  it 'prints PASS and exits 0 when the after-mean is exactly 50 ms above the baseline',
     requirement: 'cold-start-is-gated-on-the-mean-init-duration',
     scenario: 'after-mean-within-50-ms-of-the-baseline' do
    result = run_gate(before_report, fixture('after-within.txt'))

    expect(result[:exit]).to eq(0), result.inspect
    expect(result[:stdout]).to include('PASS')
  end

  it 'prints STOP with both means and exits 1 when the after-mean is 0.1 ms over the gate',
     requirement: 'cold-start-is-gated-on-the-mean-init-duration',
     scenario: 'after-mean-more-than-50-ms-above-the-baseline' do
    result = run_gate(before_report, fixture('after-above.txt'))

    expect(result[:exit]).to eq(1), result.inspect
    expect(result[:stdout]).to include('STOP').and include('670.1').and include('720.2')
  end

  it 'prints INSUFFICIENT and exits 2 when the after report has fewer than 50 cold starts',
     requirement: 'cold-start-is-gated-on-the-mean-init-duration',
     scenario: 'fewer-than-50-cold-starts-in-either-report' do
    result = run_gate(before_report, fixture('after-too-few.txt'))

    expect(result[:exit]).to eq(2), result.inspect
    expect(result[:stdout]).to include('INSUFFICIENT')
    expect(result[:stdout]).not_to include('PASS')
  end

  it 'prints INSUFFICIENT and exits 2 when the before report has fewer than 50 cold starts' do
    result = run_gate(fixture('after-too-few.txt'), before_report)

    expect(result[:exit]).to eq(2), result.inspect
    expect(result[:stdout]).to include('INSUFFICIENT')
  end

  # Exit 3 is not an OpenSpec scenario, so these two examples carry no tags.
  it 'prints ERROR and exits 3 when the after report does not exist' do
    result = run_gate(before_report, fixture('does-not-exist.txt'))

    expect(result[:exit]).to eq(3), result.inspect
    expect(result[:stdout] + result[:stderr]).to include('ERROR')
  end

  it 'prints ERROR and exits 3 when the after report has no cold starts or init mean line' do
    result = run_gate(before_report, fixture('after-unparsable.txt'))

    expect(result[:exit]).to eq(3), result.inspect
    expect(result[:stdout] + result[:stderr]).to include('ERROR')
  end

  it 'prints ERROR with the usage line and exits 3 when run with no arguments' do
    expect(File.executable?(script)).to be(true), 'bin/cold-start-gate is missing or not executable'
    stdout, stderr, status = Open3.capture3(script)

    expect(status.exitstatus).to eq(3), { exit: status.exitstatus, stdout: stdout, stderr: stderr }.inspect
    expect(stderr).to include('ERROR').and include('bin/cold-start-gate BEFORE AFTER')
  end

  it 'passes when the after-mean is below the baseline' do
    result = run_gate(fixture('after-above.txt'), fixture('after-within.txt'))

    expect(result[:exit]).to eq(0), result.inspect
  end
end
