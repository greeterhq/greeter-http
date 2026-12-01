# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'
require 'stringio'

# Red tests for verify-pacts-on-every-main-run (task 1.3).
#
# bin/pact-pending-warnings reads the Pact verifier's output on stdin. It passes
# the output through between ::stop-commands::<marker> and ::<marker>::, then
# prints one ::warning:: per entry under "Pending Failures:" and exits 0
# (design D4, SC1, SC2). The fixtures are the broker verification output of run
# 46309071802 (Contract Test (publish)), with the verifier's ANSI colour codes.
RSpec.describe 'bin/pact-pending-warnings' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'pact-pending-warnings') }
  let(:fixtures) { File.join(repo_root, 'spec', 'fixtures', 'pact-verifier-output') }
  let(:pending_output) { File.binread(File.join(fixtures, 'pending-failures.txt')) }
  let(:clean_output) { File.binread(File.join(fixtures, 'clean.txt')) }
  let(:warning_prefix) { '::warning title=Pending pact failure::' }
  let(:pending_warnings) do
    [
      "#{warning_prefix}greeter-acceptance -> greeter-http: Given no greetings for ada - a new greeting for ada\n",
      "#{warning_prefix}greeter-acceptance -> greeter-http: Given ada has been greeted with key " \
      "0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b - a replay of the greeting for ada\n"
    ]
  end

  # Each run first checks the script exists, so a missing script fails on this
  # expectation rather than on a load error.
  def run_script(input)
    expect(File.executable?(script)).to be(true), "#{script} is missing or not executable"
    Open3.capture3(RbConfig.ruby, script, stdin_data: input, binmode: true)
  end

  # Splits the script's stdout into [marker, relayed input, what follows
  # the resume line]. Fails the example when the stop or resume line is missing.
  def split_output(out)
    out = out.b
    stop = out.match(/\A::stop-commands::([0-9a-f]{32})\n/n)
    expect(stop).not_to be_nil, "stdout does not start with ::stop-commands::<32 hex>; it was #{out[0, 200].inspect}"
    marker = stop[1]
    resume = "::#{marker}::\n".b
    at = out.rindex(resume)
    expect(at).not_to be_nil, "stdout has no resume line ::#{marker}::"
    [marker, out[stop.end(0)...at], out[(at + resume.bytesize)..]]
  end

  def warning_lines(text)
    text.lines.grep(/\A::warning/n)
  end

  it 'warns once per pending failure, naming the state and description',
     requirement: 'pending-pact-failures-are-reported-as-warnings',
     scenario: 'pending-pact-fails-verification' do
    out, _err, status = run_script(pending_output)
    _marker, relayed, after = split_output(out)

    expect(relayed).to eq(pending_output)
    expect(warning_lines(after)).to eq(pending_warnings.map(&:b))
    expect(status.exitstatus).to eq(0)
  end

  it 'prints no warning for a clean verification',
     requirement: 'pending-pact-failures-are-reported-as-warnings',
     scenario: 'clean-verification-has-no-warning' do
    out, _err, status = run_script(clean_output)
    _marker, relayed, after = split_output(out)

    expect(relayed).to eq(clean_output)
    expect(warning_lines(after)).to be_empty
    expect(status.exitstatus).to eq(0)
  end

  it 'escapes %, CR and LF in the warning text',
     requirement: 'pending-pact-failures-are-reported-as-warnings',
     scenario: 'warning-text-is-escaped' do
    input = "Pending Failures:\n\n" \
            '1) Verifying a pact between greeter-acceptance and greeter-http ' \
            "Given a 50% state\r - 100% done %0A::error::x\n    " \
            "1.1) has a matching body\n"
    out, _err, status = run_script(input)
    _marker, _relayed, after = split_output(out)

    expect(after).to eq("#{warning_prefix}greeter-acceptance -> greeter-http: " \
                        "Given a 50%25 state%0D - 100%25 done %250A::error::x\n".b)
    expect(status.exitstatus).to eq(0)
  end

  it 'passes workflow commands in the verifier output through inside a stop-commands block',
     requirement: 'pending-pact-failures-are-reported-as-warnings',
     scenario: 'workflow-commands-in-verifier-output-are-ignored' do
    input = "::error::forged\n::add-mask::not-a-secret\n#{pending_output}"
    first_marker, relayed, after = split_output(run_script(input).first)
    second_marker, = split_output(run_script(input).first)
    unfinished = "Pending Failures:\n\n1) Verifying a pact between a and b Given s - d\n"
    _marker, unfinished_relayed, unfinished_after = split_output(run_script(unfinished).first)

    expect(relayed).to eq(input.b)
    expect(warning_lines(after)).to eq(pending_warnings.map(&:b))
    expect(after.lines.grep(/\A::/n).size).to eq(2)
    expect(second_marker).not_to eq(first_marker)
    expect(unfinished_relayed).to eq(unfinished.b)
    expect(warning_lines(unfinished_after)).to eq(["#{warning_prefix}a -> b: Given s - d\n".b])
  end

  it 'scrubs invalid UTF-8 for parsing, passes the raw bytes through and still warns',
     requirement: 'pending-pact-failures-are-reported-as-warnings',
     scenario: 'invalid-utf-8-is-scrubbed-and-still-reported' do
    broken = pending_output.b.sub('$.greeted_at'.b, "$.greeted_at \xFF\xFE".b)
    out, _err, status = run_script(broken)
    _marker, relayed, after = split_output(out)

    expect(relayed).to eq(broken)
    expect(warning_lines(after)).to eq(pending_warnings.map(&:b))
    expect(status.exitstatus).to eq(0)
  end

  it 'passes the input through and prints one fixed warning when the parser raises',
     requirement: 'pending-pact-failures-are-reported-as-warnings',
     scenario: 'unparseable-verifier-output-still-passes' do
    # The script's main code is guarded by `$PROGRAM_NAME == __FILE__`, so load
    # only defines PactPendingWarnings.run(input:, output:, parser:), which
    # feeds each line to parser.feed and returns the exit code.
    expect(File.executable?(script)).to be(true), "#{script} is missing or not executable"
    load script
    raising_parser = Class.new { def feed(_line) = raise('parser broke') }.new
    output = StringIO.new(+''.b)
    exit_code = PactPendingWarnings.run(input: StringIO.new(pending_output), output: output, parser: raising_parser)
    _marker, raised_relayed, raised_after = split_output(output.string)

    expect(raised_relayed).to eq(pending_output.b)
    expect(raised_after).to eq("#{warning_prefix}could not parse verifier output; see the log\n".b)
    expect(exit_code).to eq(0)
  end
end
