# frozen_string_literal: true

require 'spec_helper'
require 'open3'

# Red tests for the add-dast-zap change (capability: dast-release-gate).
#
# bin/zap-gate REPORT ACCEPTED [TODAY] reads ZAP's report_json.json and the
# accepted-risks file. Exit 0: nothing blocks. Exit 1: blocked, and nothing
# else. Exit 3: the check itself could not be made, with the reason on stderr.
#
# TODAY is passed in every example, so no example depends on the clock. With
# TODAY = 2026-06-01, accepted-medium.yaml expires 2026-08-30 (90 days ahead) and
# accepted-too-far.yaml expires 2026-08-31 (91 days ahead).
RSpec.describe 'bin/zap-gate' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(root, 'bin', 'zap-gate') }
  let(:fixtures) { File.join(root, 'spec', 'fixtures', 'zap') }
  let(:marker) { /ZAP-MARKER-(BODY|RESPONSE)/ }

  def fixture(name)
    File.join(fixtures, name)
  end

  def run_gate(report, accepted, today)
    expect(File.executable?(script)).to be(true), 'bin/zap-gate is missing or not executable'
    stdout, stderr, status = Open3.capture3(script, report, accepted, today)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr }
  end

  describe 'requirement: the gate blocks on unaccepted Medium or higher alerts' do
    it 'exits 0 and prints a count of 0 for every risk when the report has a scanned site and no alerts',
       requirement: 'the-gate-blocks-on-unaccepted-medium-or-higher-alerts',
       scenario: 'a-clean-report-passes' do
      result = run_gate(fixture('clean.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(0), result.inspect
      %w[High Medium Low Informational].each do |risk|
        expect(result[:stdout]).to match(/#{risk}\D*0\b/), "no count of 0 for #{risk}: #{result[:stdout]}"
      end
    end

    it 'exits 0 and prints the Low and Informational counts when every alert is Low or Informational',
       requirement: 'the-gate-blocks-on-unaccepted-medium-or-higher-alerts',
       scenario: 'a-report-with-only-low-alerts-passes' do
      result = run_gate(fixture('low-only.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(0), result.inspect
      expect(result[:stdout]).to match(/Low\D*1\b/)
      expect(result[:stdout]).to match(/Informational\D*1\b/)
    end

    it 'exits 1 and prints the counts and the alert, and nothing from any request or response, for a Medium alert',
       requirement: 'the-gate-blocks-on-unaccepted-medium-or-higher-alerts',
       scenario: 'a-medium-alert-blocks' do
      result = run_gate(fixture('medium.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(1), result.inspect
      expect(result[:stdout]).to match(/High\D*0\b/).and match(/Medium\D*1\b/).and match(/Low\D*1\b/)
      expect(result[:stdout]).to include('10038').and include('Content Security Policy (CSP) Header Not Set')
      expect(result[:stdout]).to match(/\b3\b/), 'the instance count 3 is not printed'
      expect(result[:stdout] + result[:stderr]).not_to match(marker)
    end

    it 'exits 1 and prints the alert for a High alert',
       requirement: 'the-gate-blocks-on-unaccepted-medium-or-higher-alerts',
       scenario: 'a-high-alert-blocks' do
      result = run_gate(fixture('high.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(1), result.inspect
      expect(result[:stdout]).to match(/High\D*1\b/)
      expect(result[:stdout]).to include('40018').and include('SQL Injection')
      expect(result[:stdout]).to match(/\b2\b/), 'the instance count 2 is not printed'
      expect(result[:stdout] + result[:stderr]).not_to match(marker)
    end

    it 'exits 0 when the Medium alert has an accepted risk that expires after TODAY',
       requirement: 'the-gate-blocks-on-unaccepted-medium-or-higher-alerts',
       scenario: 'an-accepted-medium-alert-passes' do
      result = run_gate(fixture('medium.json'), fixture('accepted-medium.yaml'), '2026-07-01')

      expect(result[:exit]).to eq(0), result.inspect
    end

    it 'exits 1 when the accepted risk expires on TODAY, because that date has passed',
       requirement: 'the-gate-blocks-on-unaccepted-medium-or-higher-alerts',
       scenario: 'an-accepted-risk-expires-and-blocks-again' do
      result = run_gate(fixture('medium.json'), fixture('accepted-medium.yaml'), '2026-08-30')

      expect(result[:exit]).to eq(1), result.inspect
      expect(result[:stdout]).to include('10038')
    end
  end

  describe 'requirement: an accepted risk expires within 90 days' do
    it 'exits 0 when the expiry is TODAY plus 90 days and a Medium alert has that pluginid',
       requirement: 'an-accepted-risk-expires-within-90-days',
       scenario: 'an-expiry-90-days-ahead-is-valid' do
      result = run_gate(fixture('medium.json'), fixture('accepted-medium.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(0), result.inspect
    end

    it 'exits 3 with the reason on stderr when the expiry is TODAY plus 91 days, even with no alerts',
       requirement: 'an-accepted-risk-expires-within-90-days',
       scenario: 'an-expiry-more-than-90-days-ahead-is-an-error' do
      result = run_gate(fixture('clean.json'), fixture('accepted-too-far.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(3), result.inspect
      expect(result[:stderr]).to match(/expires/i)
    end
  end

  describe 'requirement: exit code 1 means blocked and nothing else' do
    it 'exits 3 with the reason on stderr when the report is not valid JSON',
       requirement: 'exit-code-1-means-blocked-and-nothing-else',
       scenario: 'a-malformed-report-is-an-error-not-a-block' do
      result = run_gate(fixture('malformed.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(3), result.inspect
      expect(result[:stderr]).not_to be_empty
    end

    it 'exits 3 with the reason on stderr when the report does not exist',
       requirement: 'exit-code-1-means-blocked-and-nothing-else',
       scenario: 'a-missing-report-is-an-error-not-a-block' do
      result = run_gate(fixture('does-not-exist.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(3), result.inspect
      expect(result[:stderr]).not_to be_empty
    end

    it 'exits 3 with the reason on stderr when the report names no scanned site',
       requirement: 'exit-code-1-means-blocked-and-nothing-else',
       scenario: 'a-report-that-names-no-scanned-site-is-an-error-not-clean' do
      result = run_gate(fixture('no-site.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(3), result.inspect
      expect(result[:stderr]).not_to be_empty
    end

    it 'exits 3 with the reason on stderr when an alert has a riskcode outside 0 to 3',
       requirement: 'exit-code-1-means-blocked-and-nothing-else',
       scenario: 'an-unknown-risk-code-is-an-error' do
      result = run_gate(fixture('bad-riskcode.json'), fixture('empty.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(3), result.inspect
      expect(result[:stderr]).not_to be_empty
    end

    it 'prints no line that starts with :: when an alert name holds a newline and ::error::',
       requirement: 'exit-code-1-means-blocked-and-nothing-else',
       scenario: 'report-text-cannot-start-a-workflow-command' do
      result = run_gate(fixture('hostile-name.json'), fixture('empty.yaml'), '2026-06-01')
      lines = (result[:stdout] + result[:stderr]).lines

      expect(result[:exit]).to eq(1), result.inspect
      expect(lines).not_to be_empty
      expect(lines.grep(/\A\s*::/)).to be_empty, "a line starts with ::\n#{lines.join}"
      expect(lines.grep(/injected/).grep(/\Ainjected/)).to be_empty
    end

    it 'exits 3 with the reason on stderr when an accepted-risks entry has no owner, even with no alerts',
       requirement: 'exit-code-1-means-blocked-and-nothing-else',
       scenario: 'an-invalid-accepted-risks-entry-is-an-error' do
      result = run_gate(fixture('clean.json'), fixture('invalid-entry.yaml'), '2026-06-01')

      expect(result[:exit]).to eq(3), result.inspect
      expect(result[:stderr]).not_to be_empty
    end
  end
end
