# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

# Red tests for the harden-http-ci-before-wave-2 change (capability:
# dependency-scanning). Runs bin/security-scan with stub `bundle` and `checkov`
# first on PATH, so nothing touches the network or the real advisory database.
# The stub `bundle` fails only for `bundle-audit update` and records every call,
# so an example cannot pass because the script stopped early. A `cfn-lint` stub
# records any call too: since the remove-sam change the script must not run it.
# SECURITY_SCAN points the spec at another script (to prove it can fail).
RSpec.describe 'bin/security-scan advisory database update' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:scan) { ENV.fetch('SECURITY_SCAN', File.join(repo_root, 'bin', 'security-scan')) }
  let(:stub_dir) { Dir.mktmpdir('security-scan-stubs') }
  let(:stub_log) { File.join(stub_dir, 'calls.log') }

  after { FileUtils.remove_entry(stub_dir) }

  def write_stub(name, body)
    path = File.join(stub_dir, name)
    File.write(path, "#!/usr/bin/env bash\n#{body}\n")
    File.chmod(0o755, path)
  end

  def install_stubs
    write_stub('bundle', <<~BASH)
      echo "$*" >> "$STUB_LOG"
      case "$*" in
        *"bundle-audit update"*) exit 1 ;;
      esac
      exit 0
    BASH
    write_stub('cfn-lint', %(echo "cfn-lint $*" >> "$STUB_LOG"\nexit 0))
    write_stub('checkov', 'exit 0')
  end

  # STRICT is always set explicitly: a value of nil removes it from the
  # environment, so an inherited STRICT=1 cannot change the result.
  def run_scan(strict:)
    install_stubs
    env = { 'PATH' => "#{stub_dir}:#{ENV.fetch('PATH')}", 'STUB_LOG' => stub_log, 'STRICT' => strict }
    Open3.capture2e(env, 'bash', scan, chdir: repo_root)
  end

  def stub_calls
    File.read(stub_log).lines.map(&:strip)
  end

  it 'fails the scan under STRICT when the advisory database update fails',
     :aggregate_failures,
     requirement: 'a-failed-advisory-database-update-is-reported',
     scenario: 'update-failure-under-strict-fails-the-scan' do
    output, status = run_scan(strict: '1')

    expect(stub_calls).to include('exec bundle-audit update')
    expect(stub_calls.grep(/\Acfn-lint/)).to be_empty, 'bin/security-scan still runs cfn-lint'
    expect(output).to include('FAIL: advisory DB update failed')
    expect(output).not_to include('WARN: advisory DB update failed')
    expect(status.exitstatus).to eq(1)
  end

  it 'warns and continues without STRICT when the advisory database update fails',
     :aggregate_failures,
     requirement: 'a-failed-advisory-database-update-is-reported',
     scenario: 'update-failure-without-strict-warns-and-continues' do
    output, status = run_scan(strict: nil)

    expect(stub_calls).to include('exec bundle-audit update', 'exec bundle-audit check')
    expect(stub_calls.grep(/\Acfn-lint/)).to be_empty, 'bin/security-scan still runs cfn-lint'
    expect(output).to include('WARN: advisory DB update failed; results may be stale')
    expect(output).not_to include('FAIL: advisory DB update failed')
    expect(status.exitstatus).to eq(0)
  end
end
