# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/guard_sandbox'

# bin/agent-stop-check, guard part (change guard-and-hook-output): a protected
# change made while the guard was closed is reported, an open guard is reported in
# one line. Each example runs copies of the scripts in a throwaway git repository
# with stub bundle and openspec commands; the real suite never runs. The stop check
# does not exist before group 2 of the change, so a missing script is status 127.
RSpec.describe 'bin/agent-stop-check guard report' do
  let(:sandbox) { GuardSandbox.new }

  after { sandbox.cleanup }

  def expect_no_flag_name(*texts)
    expect(texts.join).not_to include(sandbox.flag_name)
  end

  describe 'a protected change while the guard was closed' do
    it 'is a violation',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'a-change-under-spec-while-the-guard-is-closed-is-a-violation' do
      sandbox.write('spec/a_spec.rb')

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.first).to start_with('Guard:')
      expect(result.err).to include('spec/a_spec.rb')
      expect(result.err).to match(/do not undo/i)
      expect(result.err).to match(/report them to the user/i)
      expect_no_flag_name(result.output)
    end

    it 'is not hidden by an expired flag',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'an-expired-flag-does-not-hide-a-change' do
      sandbox.set_flag(250)
      sandbox.write('spec/a_spec.rb')

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.first).to start_with('Guard:')
      expect_no_flag_name(result.output)
    end

    # Security finding S4, so no scenario tag.
    it 'is not hidden by a flag that is a symlink' do
      sandbox.symlink_flag
      sandbox.write('spec/a_spec.rb')

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.first).to start_with('Guard:')
      expect_no_flag_name(result.output)
    end

    it 'is reported when a script made it after the guard allowed the call',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'a-change-made-by-a-script-is-reported-at-the-end-of-the-turn' do
      allowed = sandbox.guard('execute_bash', { 'command' => 'cd spec && echo probe > guard_probe_b.txt' })
      sandbox.write('spec/guard_probe_b.txt', "probe\n")

      result = sandbox.stop_check

      expect(allowed.status).to eq(0)
      expect(result.status).to eq(1)
      expect(result.err).to include('Guard:')
      expect(result.err).to include('spec/guard_probe_b.txt')
      expect_no_flag_name(result.output)
    end

    it 'cuts a list of 25 paths at 10',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'more-than-10-changed-paths-are-cut-at-10' do
      25.times { |index| sandbox.write(format('spec/f%02d_spec.rb', index)) }

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.grep(%r{\A\s+spec/f\d\d_spec\.rb\s*\z}).size).to eq(10)
      expect(result.err).to match(/\b15 more\b/)
      expect_no_flag_name(result.output)
    end

    it 'is printed before the suite starts',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'the-report-is-printed-before-the-suite-starts' do
      err_file = File.join(sandbox.stubs, 'stop-check.err')
      copy = File.join(sandbox.stubs, 'stderr-when-rspec-started.txt')
      sandbox.stub('rspec', out: "1 example, 0 failures\n", hook: "cp '#{err_file}' '#{copy}'\n")
      sandbox.write('spec/a_spec.rb')

      result = sandbox.stop_check(err_to: err_file)
      seen = File.exist?(copy) ? File.read(copy, encoding: 'UTF-8') : ''

      expect(result.status).to eq(1)
      expect(seen).to include('Guard:')
      expect(seen).to include('spec/a_spec.rb')
      expect_no_flag_name(result.output, seen)
    end

    it 'prints no Guard line for a clean tree',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'a-closed-guard-with-a-clean-tree-prints-no-guard-line' do
      result = sandbox.stop_check

      expect(result.status).to eq(0)
      expect(sandbox.calls).to include('bundle exec rspec')
      expect(result.output.lines.grep(/\AGuard/)).to be_empty
      expect_no_flag_name(result.output)
    end

    it 'is reported as a failure when the changed mode fails',
       requirement: 'a-protected-change-made-while-the-guard-was-closed-is-reported',
       scenario: 'a-failing-changed-mode-is-reported-as-a-failure' do
      sandbox.failing_git

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.first).to match(/\AGuard:.*could not be listed/)
      expect_no_flag_name(result.output)
    end
  end

  describe 'an open guard' do
    it 'prints one line and no paths',
       requirement: 'an-open-guard-is-reported-in-one-line',
       scenario: 'an-open-guard-with-changes-prints-one-line-and-no-paths' do
      sandbox.set_flag(0)
      sandbox.write('spec/a_spec.rb')

      result = sandbox.stop_check

      expect(result.status).to eq(0)
      expect(result.out.lines.size).to eq(2)
      expect(result.out.lines.first).to start_with('Guard open')
      expect(result.out.lines.first).to match(/mention it to the user/i)
      expect(result.output).not_to include('spec/a_spec.rb')
      expect_no_flag_name(result.output)
    end

    it 'gives the minutes left for a flag 100 minutes old',
       requirement: 'an-open-guard-is-reported-in-one-line',
       scenario: 'the-minutes-left-follow-the-age-of-the-flag' do
      sandbox.set_flag(100)

      result = sandbox.stop_check
      numbers = result.out.lines.first.to_s.scan(/\d+/).map(&:to_i)

      expect(result.status).to eq(0)
      expect(result.out.lines.first).to start_with('Guard open')
      expect(numbers.any? { |number| (138..140).cover?(number) }).to be(true)
      expect_no_flag_name(result.output)
    end

    it 'keeps the line when the suite fails',
       requirement: 'an-open-guard-is-reported-in-one-line',
       scenario: 'the-open-guard-line-is-kept-when-the-suite-fails' do
      sandbox.set_flag(0)
      sandbox.stub('rspec', out: "1 example, 1 failure\n", status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.grep(/\AGuard open/).size).to eq(1)
      expect_no_flag_name(result.output)
    end
  end
end
