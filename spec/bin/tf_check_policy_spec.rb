# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Red tests for the plan-policies change (capability: terraform-stack), tasks.md
# 1.4: the two new first checks of bin/tf-check, `conftest verify` and the scan
# for forbidden Rego builtins.
#
# Each example copies bin/tf-check into a temporary tree with its own policy/
# and infra/terraform/ directories (the script finds them from __dir__, so it
# needs no new switch), puts a fake conftest, terraform, tflint and checkov on
# PATH, and runs it there. The fakes log each call, with the AWS variables they
# can see, and fail when FAKE_FAIL names them. Nothing real runs.
RSpec.describe 'bin/tf-check policy checks' do
  let(:repo_root) { File.expand_path('../..', __dir__) }

  def fake_tool_source
    <<~RUBY
      #!#{RbConfig.ruby}
      # frozen_string_literal: true
      require 'json'
      tool = File.basename($PROGRAM_NAME)
      names = %w[AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE]
      File.open(ENV.fetch('FAKE_LOG'), 'a') do |log|
        log.puts(JSON.generate('tool' => tool, 'args' => ARGV, 'aws' => ENV.to_h.slice(*names)))
      end
      exit(ENV.fetch('FAKE_FAIL', '') == tool ? 1 : 0)
    RUBY
  end

  # The tree: bin/tf-check (a copy), policy/, infra/terraform/<root>/ and the
  # fake tools. `policies` maps a path under policy/ to its text.
  def build_tree(dir, policies: { 'plan/ok.rego' => "package main\n" }, tools: %w[conftest terraform tflint checkov])
    tree = File.join(dir, 'tree')
    FileUtils.mkdir_p([File.join(tree, 'bin'), File.join(tree, 'infra', 'terraform', 'greeter-http'),
                       File.join(tree, 'infra', 'terraform', 'shared')])
    FileUtils.cp(File.join(repo_root, 'bin', 'tf-check'), File.join(tree, 'bin', 'tf-check'))
    policies.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(tree, 'policy', path)))
      File.write(File.join(tree, 'policy', path), text)
    end
    build_fakes(File.join(dir, 'fakes'), tools)
    tree
  end

  # The fake tools: one script, and a symlink of it for each tool name.
  def build_fakes(fakes, tools)
    FileUtils.mkdir_p(fakes)
    File.write(File.join(fakes, 'fake-tool'), fake_tool_source)
    File.chmod(0o755, File.join(fakes, 'fake-tool'))
    tools.each { |tool| File.symlink('fake-tool', File.join(fakes, tool)) }
  end

  def run_check(dir, tree, fail_tool: '')
    log = File.join(dir, 'tools.log')
    env = { 'PATH' => "#{File.join(dir, 'fakes')}:/usr/bin:/bin", 'HOME' => dir, 'FAKE_LOG' => log,
            'FAKE_FAIL' => fail_tool, 'AWS_ACCESS_KEY_ID' => 'id', 'AWS_SECRET_ACCESS_KEY' => 'secret',
            'AWS_SESSION_TOKEN' => 'token', 'AWS_PROFILE' => 'profile' }
    stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, File.join(tree, 'bin', 'tf-check'),
                                            chdir: tree, unsetenv_others: true)
    calls = File.exist?(log) ? File.readlines(log).map { |line| JSON.parse(line) } : []
    { exit: status.exitstatus, stdout: stdout, stderr: stderr, calls: calls }
  end

  def tools_of(result) = result[:calls].map { |call| call['tool'] }

  it 'runs conftest verify first, with the AWS variables removed',
     requirement: 'bin-tf-check-verifies-the-plan-policies',
     scenario: 'the-verify-runs-first-with-the-aws-variables-removed' do
    Dir.mktmpdir do |dir|
      tree = build_tree(dir)
      result = run_check(dir, tree)
      first = result[:calls].first

      expect(result[:exit]).to eq(0), "#{result[:stdout]}#{result[:stderr]}"
      expect(first && first['tool']).to eq('conftest')
      expect(first['args']).to eq(['verify', '--policy', File.join(File.realpath(tree), 'policy', 'plan')])
      expect(first['aws']).to eq({}), 'conftest could see AWS variables'
      lines = result[:stdout].lines
      expect(lines.index("tf-check: policy verify\n")).to be < lines.index("tf-check: greeter-http fmt\n")
    end
  end

  it 'fails with a fixed message when conftest is missing',
     requirement: 'bin-tf-check-verifies-the-plan-policies',
     scenario: 'a-missing-conftest-fails-with-a-fixed-message' do
    Dir.mktmpdir do |dir|
      tree = build_tree(dir, tools: %w[terraform tflint checkov])
      result = run_check(dir, tree)

      expect(result[:exit]).to eq(1)
      expect(result[:stderr]).to eq("tf-check: conftest is not installed; run: brew install conftest\n")
      expect(result[:calls]).to eq([])
    end
  end

  it 'stops when conftest verify fails',
     requirement: 'bin-tf-check-verifies-the-plan-policies',
     scenario: 'a-failed-verify-stops-the-checks' do
    Dir.mktmpdir do |dir|
      tree = build_tree(dir)
      result = run_check(dir, tree, fail_tool: 'conftest')

      expect(result[:exit]).to eq(1)
      expect(result[:stderr]).to eq("tf-check: policy verify failed\n")
      expect(tools_of(result)).to eq(['conftest'])
    end
  end

  it 'fails on each forbidden builtin, in a policy, a test file and a comment',
     requirement: 'bin-tf-check-rejects-forbidden-rego-builtins',
     scenario: 'each-forbidden-builtin-fails-the-check' do
    calls = {
      'http.send' => 'r := http.send({})', 'opa.runtime' => 'r := opa.runtime()',
      'net.lookup_ip_addr' => 'r := net.lookup_ip_addr("example.com")', 'trace' => 'trace("m")', 'print' => 'print("m")'
    }
    places = {
      'plan/x.rego' => ->(call) { "package main\n\n#{call}\n" },
      'plan/lib/x_test.rego' => ->(call) { "package lib.x_test\n\n#{call}\n" },
      'plan/x.rego (comment)' => ->(call) { "package main\n\n# #{call}\n" }
    }
    calls.each do |builtin, call|
      places.each do |place, text|
        path = place.sub(' (comment)', '')
        Dir.mktmpdir do |dir|
          result = run_check(dir, build_tree(dir, policies: { path => text.call(call) }))

          expect(result[:exit]).to eq(1), "#{builtin} in #{place}: exit #{result[:exit]}"
          expect(result[:stderr]).to eq("tf-check: policy/#{path} uses #{builtin}\n"), "#{builtin} in #{place}"
          expect(result[:calls]).to eq([]), "#{builtin} in #{place}: a tool ran"
        end
      end
    end
  end

  it 'does not let whitespace hide a builtin',
     requirement: 'bin-tf-check-rejects-forbidden-rego-builtins',
     scenario: 'whitespace-does-not-hide-a-builtin' do
    spelled = {
      'http.send' => 'r := http . send({})', 'opa.runtime' => 'r := opa.runtime ()',
      'trace' => 'trace ("m")', 'print' => 'print ("m")'
    }
    spelled.each do |builtin, text|
      Dir.mktmpdir do |dir|
        result = run_check(dir, build_tree(dir, policies: { 'plan/x.rego' => "package main\n\n#{text}\n" }))

        expect(result[:exit]).to eq(1), "#{text}: exit #{result[:exit]}"
        expect(result[:stderr]).to include("uses #{builtin}"), text
      end
    end
  end

  it 'passes other text and goes on to the Terraform checks',
     requirement: 'bin-tf-check-rejects-forbidden-rego-builtins',
     scenario: 'other-text-passes' do
    words = <<~REGO
      package main

      # traceable, stacktrace, data.trace and my_http_send are only words.
      message := sprintf("%s", [1])
      label := printable(x)
      other := my_print(x)
      third := data.lib.print(x)
    REGO
    Dir.mktmpdir do |dir|
      tree = build_tree(dir, policies: { 'plan/words.rego' => words })
      real = File.join(repo_root, 'policy', 'plan')
      FileUtils.cp_r(real, File.join(tree, 'policy')) if Dir.exist?(real)
      result = run_check(dir, tree)

      expect(result[:exit]).to eq(0), "#{result[:stdout]}#{result[:stderr]}"
      expect(tools_of(result).first).to eq('conftest')
      expect(tools_of(result)).to include('terraform', 'tflint', 'checkov')
    end
  end
end
