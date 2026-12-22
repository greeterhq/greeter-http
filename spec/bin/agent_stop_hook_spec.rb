# frozen_string_literal: true

require 'spec_helper'
require 'json'

# The Stop hook of .kiro/hooks/tdd-guards.json and the two scripts it relies on
# (change guard-and-hook-output). These examples read the real files of the
# repository and run nothing.
RSpec.describe 'the stop hook and its scripts' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:scripts) { %w[guard-test-edits agent-stop-check].to_h { |name| [name, File.join(repo_root, 'bin', name)] } }

  def script_text(file)
    File.exist?(file) ? File.read(file, encoding: 'UTF-8') : ''
  end

  it 'runs the stop check from the Stop hook',
     requirement: 'the-stop-hook-runs-the-check',
     scenario: 'the-stop-hook-command-is-the-check' do
    hooks = JSON.parse(File.read(File.join(repo_root, '.kiro', 'hooks', 'tdd-guards.json'))).fetch('hooks')
    hook = hooks.find { |entry| entry['name'] == 'full-suite-when-agent-stops' }
    version = File.read(File.join(repo_root, '.ruby-version')).strip

    expect(hook).not_to be_nil
    expect(hook['trigger']).to eq('Stop')
    expect(hook['timeout']).to eq(300)
    expect(hook.dig('action', 'command'))
      .to eq("source \"$HOME/.rvm/environments/ruby-#{version}\" && bin/agent-stop-check")
  end

  it 'keeps both scripts executable with an env bash shebang',
     requirement: 'the-stop-hook-runs-the-check',
     scenario: 'both-scripts-are-executable' do
    expect(scripts.values.map { |file| File.executable?(file) }).to eq([true, true])
    expect(scripts.values.map { |file| script_text(file).lines.first.to_s.chomp })
      .to eq(['#!/usr/bin/env bash', '#!/usr/bin/env bash'])
  end

  it 'uses no jq, GNU-only option or bash 4 syntax',
     requirement: 'the-stop-hook-runs-the-check',
     scenario: 'the-scripts-use-no-jq-gnu-only-option-or-bash-4-syntax' do
    forbidden = [/\bjq\b/, /\bstat\s+-c\b/, /\bdate\s+-d\b/, /\breadlink\s+-f\b/, /\bsed\s+-[a-zA-Z]*r\b/,
                 /\bgrep\s+-[a-zA-Z]*P\b/, /\bmapfile\b/, /\breadarray\b/, /\bdeclare\s+-A\b/,
                 /\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)/]
    texts = scripts.transform_values { |file| script_text(file) }

    expect(texts.values.map(&:empty?)).to eq([false, false])
    texts.each_value do |text|
      expect(forbidden.filter_map { |pattern| pattern.source if pattern.match?(text) }).to be_empty
    end
  end
end
