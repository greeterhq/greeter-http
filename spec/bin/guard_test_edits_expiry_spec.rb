# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/guard_sandbox'

# bin/guard-test-edits: the opening of the guard expires (change
# guard-and-hook-output). Each example runs a copy of the script in a throwaway
# git repository. The age of the flag is set with File.utime; nothing waits.
RSpec.describe 'bin/guard-test-edits flag expiry' do
  let(:sandbox) { GuardSandbox.new }
  let(:spec_write) { { 'path' => 'spec/a_spec.rb', 'text' => 'x' } }

  after { sandbox.cleanup }

  it 'keeps the guard open for a flag younger than 240 minutes',
     requirement: 'the-opening-of-the-guard-expires',
     scenario: 'a-flag-younger-than-240-minutes-keeps-the-guard-open' do
    sandbox.set_flag(230)

    result = sandbox.guard('fs_write', spec_write)

    expect(result.status).to eq(0)
    expect(result.err).to eq('')
    expect(sandbox.log_rows.last&.fetch(3)).to eq('protected path, flag present')
  end

  it 'blocks a file tool when the flag is 250 minutes old',
     requirement: 'the-opening-of-the-guard-expires',
     scenario: 'an-expired-flag-blocks-a-file-tool' do
    sandbox.set_flag(250)

    result = sandbox.guard('fs_write', spec_write)

    expect(result.status).to eq(2)
    expect(result.err).to start_with('Blocked:')
    expect(result.err).to include('tests-open')
    expect(sandbox.log_rows.last&.fetch(3)).to eq('protected path, flag expired')
  end

  it 'blocks a shell write when the flag is 250 minutes old',
     requirement: 'the-opening-of-the-guard-expires',
     scenario: 'an-expired-flag-blocks-a-shell-write' do
    sandbox.set_flag(250)

    result = sandbox.guard('execute_bash', { 'command' => 'echo hi > spec/zz.txt' })

    expect(result.status).to eq(2)
    expect(result.err).to include('tests-open')
    expect(sandbox.log_rows.last&.fetch(3)).to eq('shell write to protected path, flag expired')
  end

  it 'leaves an expired flag in place with its modification time',
     requirement: 'the-opening-of-the-guard-expires',
     scenario: 'an-expired-flag-is-left-in-place' do
    sandbox.set_flag(250)
    before_time = File.mtime(sandbox.flag_path)

    result = sandbox.guard('fs_write', spec_write)

    expect(result.status).to eq(2)
    expect(File.exist?(sandbox.flag_path)).to be(true)
    expect(File.mtime(sandbox.flag_path)).to eq(before_time)
  end

  it 'does not count a symlink to a fresh file as an open flag',
     requirement: 'the-opening-of-the-guard-expires',
     scenario: 'a-symlink-is-not-an-open-flag' do
    sandbox.symlink_flag

    result = sandbox.guard('fs_write', spec_write)

    expect(result.status).to eq(2)
    expect(sandbox.log_rows.last&.fetch(3)).to eq('protected path, no flag')
  end
end
