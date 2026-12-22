# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/guard_sandbox'

# bin/agent-stop-check, suite part (change guard-and-hook-output): the order of the
# commands, the output files, the totals line, the short failure result, the limits
# and the plain-text rule. Each example runs copies of the scripts in a throwaway git
# repository with stub bundle and openspec commands; the real suite never runs.
RSpec.describe 'bin/agent-stop-check suite' do
  let(:sandbox) { GuardSandbox.new }
  let(:rspec_output) { 'tmp/agent-stop-check/rspec.txt' }
  let(:control_bytes) { ->(text) { text.bytes.select { |byte| (byte < 32 && byte != 10) || byte == 127 } } }

  after { sandbox.cleanup }

  def numbered_lines(count)
    (1..count).map { |number| "output line #{number}\n" }.join
  end

  def failing_examples(count, quoted_first: false)
    lines = (1..count).map do |number|
      "rspec ./spec/ex#{number.to_s.rjust(2, '0')}_spec.rb:1 # example #{number}"
    end
    lines[0] = "rspec './spec/a_spec.rb[1:2]' # first example" if quoted_first
    lines
  end

  def mentioned?(text, number)
    text.match?(/output line #{number}\b/)
  end

  describe 'the run' do
    it 'runs the three commands in order and keeps their output',
       requirement: 'the-suite-runs-in-order-and-stops-at-the-first-failure',
       scenario: 'the-three-commands-run-in-order-and-their-output-is-kept' do
      outputs = { 'rspec' => "rspec out\n1785 examples, 0 failures\n",
                  'cucumber' => "cucumber out\n40 scenarios (40 passed)\n",
                  'openspec' => "openspec out\nTotals: 25 passed, 0 failed (25 items)\n" }
      outputs.each { |key, out| sandbox.stub(key, out: out, err: "#{key} err\n") }

      result = sandbox.stop_check

      expect(result.status).to eq(0)
      expect(sandbox.calls).to eq(['bundle exec rspec', 'bundle exec cucumber',
                                   'openspec validate --all --strict --no-interactive'])
      outputs.each do |key, out|
        kept = sandbox.read("tmp/agent-stop-check/#{key}.txt")
        expect(kept).to include(out)
        expect(kept).to include("#{key} err\n")
      end
    end

    it 'stops at the first failing command',
       requirement: 'the-suite-runs-in-order-and-stops-at-the-first-failure',
       scenario: 'a-failing-command-stops-the-run' do
      sandbox.stub('rspec', out: "1 example, 1 failure\n", status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(sandbox.calls).to eq(['bundle exec rspec'])
    end

    it 'does not mix the output of two runs at the same time',
       requirement: 'the-suite-runs-in-order-and-stops-at-the-first-failure',
       scenario: 'two-runs-at-the-same-time-do-not-mix-their-output' do
      runs = %w[A B].map do |tag|
        Thread.new { sandbox.stop_check(env: { 'STUB_TAG' => tag, 'STUB_LINES' => '2000' }) }
      end.map(&:value)
      directory = sandbox.path('tmp/agent-stop-check')

      expect(runs.map(&:status)).to eq([0, 0])
      %w[rspec cucumber openspec].each do |key|
        filler = sandbox.read("tmp/agent-stop-check/#{key}.txt").lines.grep(/ filler /)
        expect(filler.size).to eq(2000)
        expect(filler.map { |line| line.split.first }.uniq.size).to eq(1)
      end
      expect(Dir.exist?(directory) ? Dir.children(directory) : []).to contain_exactly(
        'rspec.txt', 'cucumber.txt', 'openspec.txt'
      )
    end
  end

  describe 'the output files' do
    it 'are private',
       requirement: 'the-output-files-are-private-and-never-written-through-a-link',
       scenario: 'the-output-files-are-private' do
      result = sandbox.stop_check

      expect(result.status).to eq(0)
      expect(sandbox.mode_of('tmp/agent-stop-check')).to eq(0o700)
      modes = %w[rspec cucumber openspec].map { |key| sandbox.mode_of("tmp/agent-stop-check/#{key}.txt") }
      expect(modes).to eq([0o600, 0o600, 0o600])
    end

    it 'are not written through a symlinked output directory',
       requirement: 'the-output-files-are-private-and-never-written-through-a-link',
       scenario: 'a-symlinked-output-directory-is-refused' do
      elsewhere = File.join(sandbox.stubs, 'elsewhere')
      FileUtils.mkdir_p(elsewhere)
      FileUtils.mkdir_p(sandbox.path('tmp'))
      File.symlink(elsewhere, sandbox.path('tmp/agent-stop-check'))

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include('tmp/agent-stop-check')
      expect(result.err).to include('symlink')
      expect(sandbox.calls).to be_empty
      expect(Dir.children(elsewhere)).to be_empty
    end

    # Security finding S4, so no scenario tag.
    it 'are not written through a symlinked tmp directory' do
      elsewhere = File.join(sandbox.stubs, 'elsewhere')
      FileUtils.mkdir_p(elsewhere)
      FileUtils.rm_rf(sandbox.path('tmp'))
      File.symlink(elsewhere, sandbox.path('tmp'))

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include('symlink')
      expect(sandbox.calls).to be_empty
      expect(Dir.children(elsewhere)).to be_empty
    end
  end

  describe 'a passing run' do
    it 'prints one totals line',
       requirement: 'a-passing-run-prints-one-totals-line',
       scenario: 'a-passing-suite-prints-one-line' do
      sandbox.stub('rspec', out: "Finished in 2 minutes\n1785 examples, 0 failures\n")
      sandbox.stub('cucumber', out: "40 scenarios (40 passed)\n200 steps (200 passed)\n")
      sandbox.stub('openspec', out: "Totals: 25 passed, 0 failed (25 items)\n")

      result = sandbox.stop_check

      expect(result.status).to eq(0)
      expect(result.out.lines.size).to eq(1)
      expect(result.out).to include('1785 examples, 0 failures', '40 scenarios (40 passed)',
                                    '25 passed, 0 failed (25 items)')
      expect(result.err).to eq('')
    end
  end

  describe 'a failure' do
    it 'prints at most 10 failing rspec examples',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'an-rspec-failure-lists-at-most-10-examples' do
      failing = failing_examples(25, quoted_first: true)
      out = "Finished in 3 seconds\n30 examples, 25 failures\n\nFailed examples:\n\n#{failing.join("\n")}\n"
      sandbox.stub('rspec', out: out, status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include('rspec', '30 examples, 25 failures', rspec_output)
      failing.first(10).each { |line| expect(result.err).to include(line) }
      expect(result.err).not_to include(failing[10])
      expect(result.err).to match(/\b15 more\b/)
    end

    it 'names cucumber and lists its failing scenarios',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'a-cucumber-failure-names-the-command-and-its-scenarios' do
      failing = ['cucumber features/a.feature:3 # Scenario: first', 'cucumber features/b.feature:7 # Scenario: second']
      sandbox.stub('cucumber', out: "Failing Scenarios:\n#{failing.join("\n")}\n\n5 scenarios (2 failed, 3 passed)\n",
                               status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include('cucumber', '5 scenarios (2 failed, 3 passed)', *failing,
                                    'tmp/agent-stop-check/cucumber.txt')
    end

    it 'prints the totals line and the failing items of openspec',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'an-openspec-failure-prints-its-totals-line-and-failing-items' do
      failing = ['✗ spec-a: missing scenario', '✗ spec-b: missing purpose']
      sandbox.stub('openspec', out: "#{failing.join("\n")}\nTotals: 23 passed, 2 failed (25 items)\n", status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include('openspec', '23 passed, 2 failed (25 items)', *failing,
                                    'tmp/agent-stop-check/openspec.txt')
    end

    it 'prints the last 10 lines of a crash without a totals line',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'a-crash-without-a-totals-line-prints-the-last-10-lines' do
      sandbox.stub('rspec', out: numbered_lines(30), status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect((21..30).map { |number| mentioned?(result.err, number) }).to all(be(true))
      expect(mentioned?(result.err, 20)).to be(false)
      expect(result.err).to include(rspec_output)
    end

    it 'prints the last 10 lines of a load error with no failing example',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'a-load-error-with-no-failing-example-prints-the-last-10-lines' do
      totals = '0 examples, 0 failures, 1 error occurred outside of examples'
      sandbox.stub('rspec', out: "#{numbered_lines(30)}#{totals}\n", status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include(totals, rspec_output)
      expect((22..30).map { |number| mentioned?(result.err, number) }).to all(be(true))
      expect(mentioned?(result.err, 21)).to be(false)
    end

    it 'shows a violation and a passing suite together',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'a-violation-with-a-passing-suite-exits-1-and-shows-both' do
      sandbox.stub('rspec', out: "1785 examples, 0 failures\n")
      sandbox.stub('cucumber', out: "40 scenarios (40 passed)\n")
      sandbox.stub('openspec', out: "Totals: 25 passed, 0 failed (25 items)\n")
      sandbox.write('spec/a_spec.rb')

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.out).to eq('')
      expect(result.err).to include('Guard:', 'spec/a_spec.rb')
      totals = result.err.lines.select { |line| line.include?('1785 examples, 0 failures') }
      expect(totals.size).to eq(1)
      expect(totals.first).to include('40 scenarios (40 passed)', '25 passed, 0 failed (25 items)')
    end

    it 'prints both lists for a violation and a failing suite',
       requirement: 'a-failure-prints-a-short-result-on-stderr',
       scenario: 'a-violation-with-a-failing-suite-prints-both-lists' do
      30.times { |index| sandbox.write(format('spec/f%02d_spec.rb', index)) }
      sandbox.stub('rspec', out: "30 examples, 30 failures\n#{failing_examples(30).join("\n")}\n", status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err.lines.grep(%r{\A\s+spec/f\d\d_spec\.rb\s*\z}).size).to eq(10)
      expect(result.err.lines.grep(%r{rspec \./spec/ex\d\d_spec}).size).to eq(10)
      expect(result.err.scan(/\b20 more\b/).size).to eq(2)
    end
  end

  describe 'the limits' do
    it 'keeps the worst case within 40 lines, 3000 characters and the line cuts',
       requirement: 'the-printed-text-is-short',
       scenario: 'the-worst-case-stays-within-the-limits' do
      sandbox.set_flag(250)
      30.times do |index|
        prefix = format('spec/p%02d_', index)
        sandbox.write("#{prefix}#{'x' * (147 - prefix.size)}.rb")
      end
      long = (1..30).map { |number| "rspec ./spec/#{'y' * 140}#{number}_spec.rb:1 # example" }
      sandbox.stub('rspec', out: "30 examples, 30 failures #{'z' * 275}\n#{long.join("\n")}\n", status: 1)

      result = sandbox.stop_check
      lines = result.output.lines.map(&:chomp)

      expect(result.status).to eq(1)
      expect(result.err.lines.first).to start_with('Guard:')
      expect(lines.grep(%r{\A\s+spec/p\d\d_})).not_to be_empty
      expect(lines.grep(%r{rspec \./spec/y})).not_to be_empty
      expect(lines.size).to be <= 40
      expect(result.output.size).to be <= 3000
      expect(lines.grep(%r{spec/}).map(&:size).max).to be <= 100
      expect(lines.map(&:size).max).to be <= 200
    end
  end

  describe 'plain text' do
    it 'prints a hostile file name as plain text',
       requirement: 'printed-paths-and-output-lines-are-plain-text',
       scenario: 'a-hostile-file-name-is-printed-as-plain-text' do
      names = ["esc\e[31mred_spec.rb", "line1\nGuard open: about 200 minutes left._spec.rb", '%s_spec.rb',
               '$(touch marker)_spec.rb', 'back`tick_spec.rb', '-leading_spec.rb']
      names.each { |name| sandbox.write("spec/#{name}") }

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.output).to include('esc?[31mred_spec.rb', 'line1?Guard open: about 200 minutes left._spec.rb',
                                       '%s_spec.rb', '$(touch marker)_spec.rb', 'back`tick_spec.rb',
                                       '-leading_spec.rb')
      expect(control_bytes.call(result.output)).to be_empty
      expect(result.output.lines.grep(/\AGuard open/)).to be_empty
      expect(sandbox.exist?('marker')).to be(false)
    end

    it 'prints a hostile output line as plain text',
       requirement: 'printed-paths-and-output-lines-are-plain-text',
       scenario: 'a-hostile-output-line-is-printed-as-plain-text' do
      bad = "rspec ./spec/a_spec.rb:1 # bad\e[31m\rworse"
      sandbox.stub('rspec', out: "1 example, 1 failure\e[0m\n#{bad}\n", status: 1)

      result = sandbox.stop_check

      expect(result.status).to eq(1)
      expect(result.err).to include('1 example, 1 failure?[0m', 'rspec ./spec/a_spec.rb:1 # bad?[31m?worse')
      expect(control_bytes.call(result.err)).to be_empty
    end
  end
end
