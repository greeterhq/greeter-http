# frozen_string_literal: true

require 'spec_helper'
require 'json'
require_relative '../support/guard_sandbox'

# bin/guard-test-edits (change guard-and-hook-output): what the guard protects
# (the stop check, Rego tests, createHook, the tool:: prefix) and its refusal of
# escaped paths. Each example runs a copy of the script in a throwaway git repository.
RSpec.describe 'bin/guard-test-edits protection' do
  let(:sandbox) { GuardSandbox.new }

  after { sandbox.cleanup }

  def write_to(path)
    sandbox.guard('fs_write', { 'path' => path, 'text' => 'x' })
  end

  # A raw payload: JSON.generate would not write the escapes under test.
  def raw_payload(path_literal)
    '{"hook_event_name":"PreToolUse","tool_name":"fs_write","tool_input":{"path":"' \
      "#{path_literal}\",\"text\":\"x\"}}"
  end

  it 'blocks a path with a JSON escape whatever the flag',
     requirement: 'the-guard-does-not-trust-escaped-paths',
     scenario: 'a-path-with-a-json-escape-is-blocked' do
    runs = [false, true].flat_map do |fresh|
      fresh ? sandbox.set_flag(0) : FileUtils.rm_f(sandbox.flag_path)
      ['spec\/a_spec.rb', '\u0073pec/a_spec.rb'].map do |literal|
        result = sandbox.guard_raw(raw_payload(literal))
        [result.status, sandbox.log_rows.last&.fetch(3)]
      end
    end

    expect(runs).to eq([[2, 'escaped path']] * 4)
  end

  it 'protects a Rego test at any depth',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'a-rego-test-at-any-depth-is-protected' do
    results = ['policy/a_test.rego', 'policy/x/y/b_test.rego'].map { |path| write_to(path) }

    expect(results.map(&:status)).to eq([2, 2])
    expect(results.map { |result| result.err.start_with?('Blocked:') }).to eq([true, true])
  end

  it 'leaves other Rego files writable',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'other-rego-files-stay-writable' do
    result = write_to('policy/a.rego')

    expect(result.status).to eq(0)
    expect(sandbox.log_rows.last&.fetch(3)).to eq('unprotected path')
  end

  it 'protects the stop check script from file tools and shell writes',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'the-stop-check-script-is-protected' do
    file_tool = write_to('bin/agent-stop-check')
    shell = sandbox.guard('execute_bash', { 'command' => 'echo x > bin/agent-stop-check' })

    expect([file_tool.status, shell.status]).to eq([2, 2])
  end

  it 'decides a tool name with the tool prefix like the bare name',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'a-tool-name-with-the-tool-prefix-is-decided-like-the-bare-name' do
    relocate = sandbox.guard('tool::smart_relocate',
                             { 'sourcePath' => 'spec/a.rb', 'destinationPath' => 'lib/b.rb' })
    rename = sandbox.guard('tool::semantic_rename',
                           { 'path' => 'features/support/env.rb', 'line' => 1, 'character' => 1 })

    expect([relocate.status, rename.status]).to eq([2, 2])
  end

  it 'blocks createHook while the guard is closed or expired, logging the tool name only',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'createhook-is-blocked-while-the-guard-is-closed' do
    input = { 'name' => 'hook-payload-4711', 'description' => 'payload text 4711' }
    absent = sandbox.guard('createHook', input)
    absent_reason = sandbox.log_rows.last&.fetch(3)
    sandbox.set_flag(250)
    expired = sandbox.guard('createHook', input)
    expired_reason = sandbox.log_rows.last&.fetch(3)

    expect([absent.status, expired.status]).to eq([2, 2])
    expect([absent_reason, expired_reason]).to eq(['protected tool, no flag', 'protected tool, flag expired'])
    expect(sandbox.read('tmp/guard.log')).to include('createHook')
    expect(sandbox.read('tmp/guard.log')).not_to include('4711')
  end

  it 'allows createHook while the guard is open',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'createhook-is-allowed-while-the-guard-is-open' do
    sandbox.set_flag(0)

    result = sandbox.guard('createHook', { 'name' => 'x' })

    expect(result.status).to eq(0)
    expect(sandbox.log_rows.last&.fetch(3)).to eq('protected tool, flag present')
  end

  it 'blocks createHook naming the flag even when the guard is open',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'createhook-naming-the-flag-is-blocked-even-when-the-guard-is-open' do
    sandbox.set_flag(0)

    result = sandbox.guard('createHook', { 'text' => "touch tmp/#{sandbox.flag_name}" })

    expect(result.status).to eq(2)
    expect(sandbox.log_rows.last&.fetch(3)).to eq('agent touched the flag')
  end

  it 'matches createHook and every tool the old matcher matched',
     requirement: 'the-guard-protects-the-stop-check-rego-tests-and-createhook',
     scenario: 'the-hook-matcher-includes-createhook' do
    file = File.join(GuardSandbox::REPO_ROOT, '.kiro', 'hooks', 'tdd-guards.json')
    hook = JSON.parse(File.read(file)).fetch('hooks').find { |entry| entry['name'] == 'protect-tests-during-apply' }
    matcher = Regexp.new("\\A(?:#{hook.fetch('matcher')})\\z")
    old_tools = %w[fs_write str_replace fs_append delete_file smart_relocate semantic_rename
                   execute_bash run_command]

    expect(old_tools.grep_v(matcher)).to be_empty
    expect(matcher.match?('createHook')).to be(true)
  end
end
