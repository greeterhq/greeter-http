# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/guard_sandbox'

# bin/guard-test-edits --changed (change guard-and-hook-output): lists the
# protected paths with an uncommitted change. Each example runs a copy of the script
# in a throwaway git repository with no flag.
RSpec.describe 'bin/guard-test-edits --changed' do
  let(:sandbox) { GuardSandbox.new }

  after { sandbox.cleanup }

  def changed(**options)
    sandbox.run_script('guard-test-edits', '--changed', **options)
  end

  def listed(result)
    result.out.lines.map(&:chomp)
  end

  it 'lists an untracked file in a new protected directory',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'an-untracked-file-in-a-new-protected-directory-is-listed' do
    sandbox.write('spec/new_dir/a_spec.rb')

    result = changed

    expect(result.out).to eq("spec/new_dir/a_spec.rb\n")
    expect(result.status).to eq(0)
  end

  it 'lists a deleted protected file',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'a-deleted-protected-file-is-listed' do
    sandbox.write('spec/a_spec.rb')
    sandbox.commit
    sandbox.delete('spec/a_spec.rb')

    result = changed

    expect(result.out).to eq("spec/a_spec.rb\n")
    expect(result.status).to eq(0)
  end

  it 'lists staged and unstaged changes',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'staged-and-unstaged-changes-are-listed' do
    sandbox.write('spec/a_spec.rb')
    sandbox.write('spec/b_spec.rb')
    sandbox.commit
    sandbox.write('spec/a_spec.rb', "changed a\n")
    sandbox.write('spec/b_spec.rb', "changed b\n")
    sandbox.git('add', 'spec/a_spec.rb')

    result = changed

    expect(listed(result)).to contain_exactly('spec/a_spec.rb', 'spec/b_spec.rb')
    expect(result.status).to eq(0)
  end

  it 'lists the old and the new path of a rename',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'a-rename-lists-the-old-and-the-new-path' do
    sandbox.write('spec/a_spec.rb')
    sandbox.commit
    sandbox.git('mv', 'spec/a_spec.rb', 'spec/b_spec.rb')

    result = changed

    expect(listed(result)).to contain_exactly('spec/a_spec.rb', 'spec/b_spec.rb')
    expect(result.status).to eq(0)
  end

  it 'prints a path with a space whole',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'a-path-with-a-space-is-printed-whole' do
    sandbox.write('spec/with space_spec.rb')

    result = changed

    expect(result.out).to eq("spec/with space_spec.rb\n")
    expect(result.status).to eq(0)
  end

  it 'does not list unprotected changes',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'unprotected-changes-are-not-listed' do
    sandbox.write('lib/x.rb')
    sandbox.write('policy/a.rego')

    result = changed

    expect(sandbox.git('status', '--porcelain', '-uall').out).to include('lib/x.rb', 'policy/a.rego')
    expect(result.out).to eq('')
    expect(result.status).to eq(0)
  end

  it 'prints nothing for a clean tree',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'a-clean-tree-prints-nothing' do
    expect(sandbox.git('status', '--porcelain', '-uall').out).to eq('')

    result = changed

    expect(result.out).to eq('')
    expect(result.err).to eq('')
    expect(result.status).to eq(0)
  end

  it 'lists a path exactly when hook mode blocks an fs_write to it',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'both-modes-use-one-protected-path-pattern' do
    paths = %w[spec/x features/x .kiro/hooks/x.json bin/guard-test-edits bin/agent-stop-check
               policy/x_test.rego policy/a/b/x_test.rego infra/terraform/greeter-http/tests/x.hcl
               policy/x.rego lib/x.rb]
    paths.each { |path| sandbox.change(path) }

    result = changed
    lines = listed(result)
    blocked = paths.select { |path| sandbox.guard('fs_write', { 'path' => path, 'text' => 'x' }).status == 2 }

    expect(result.status).to eq(0)
    expect(lines).not_to be_empty
    expect(blocked).not_to be_empty
    paths.each do |path|
      expect(lines.include?(path)).to eq(blocked.include?(path)), "#{path}: listed=#{lines.include?(path)}"
    end
  end

  it 'does not wait for stdin',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'the-changed-mode-does-not-wait-for-stdin' do
    sandbox.write('spec/a_spec.rb')
    reader, writer = IO.pipe

    begin
      result = changed(stdin: reader, timeout: 5)
    ensure
      reader.close
      writer.close
    end

    expect(result.timed_out).to be(false)
    expect(result.status).to eq(0)
    expect(result.out).to eq("spec/a_spec.rb\n")
  end

  it 'does not run a command that repository config sets as core.fsmonitor',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'repository-config-cannot-run-a-command-through-git' do
    marker = File.join(sandbox.stubs, 'fsmonitor-marker')
    hook = File.join(sandbox.stubs, 'fsmonitor-hook')
    File.write(hook, "#!/bin/bash\ntouch '#{marker}'\n")
    File.chmod(0o755, hook)
    sandbox.write('spec/a_spec.rb')
    sandbox.git('config', 'core.fsmonitor', hook)
    sandbox.git('status')
    expect(File.exist?(marker)).to be(true) # premise: plain git status does run the hook
    File.delete(marker)

    result = changed

    expect(result.out).to eq("spec/a_spec.rb\n")
    expect(result.status).to eq(0)
    expect(File.exist?(marker)).to be(false)
  end

  # Design D2, so no scenario tag: git status normally rewrites a stale index, and
  # that takes the lock a commit in the user's terminal needs.
  it 'does not write the git index' do
    sandbox.write('lib/x.rb')
    sandbox.commit
    old = Time.now - 3600
    File.utime(old, old, sandbox.path('lib/x.rb'))
    sandbox.write('spec/a_spec.rb')
    before_index = File.binread(sandbox.path('.git/index'))

    result = changed

    expect(result.out).to eq("spec/a_spec.rb\n")
    expect(File.binread(sandbox.path('.git/index')) == before_index).to be(true)
  end

  it 'exits 1 with a message when git fails',
     requirement: 'a-changed-mode-lists-protected-paths-with-uncommitted-changes',
     scenario: 'a-failing-git-makes-the-changed-mode-fail' do
    sandbox.failing_git

    result = changed

    expect(result.status).to eq(1)
    expect(result.out).to eq('')
    expect(result.err).not_to be_empty
  end
end
