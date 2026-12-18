# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Tests for bin/tf-check (capability: terraform-stack), as adopt-shared-roles
# extends it to both roots (design.md D7).
#
# bin/tf-check runs from the repo root with spec/fixtures/tf_check/bin first on
# PATH: fake terraform, tflint and checkov that log each call and fail when
# told to, optionally for one root only. Nothing real runs.
RSpec.describe 'bin/tf-check' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-check') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'tf_check', 'bin') }
  let(:roots) { %w[greeter-http shared] }
  let(:checks) { %w[fmt init validate tflint checkov test] }

  def root_path(name) = File.join(repo_root, 'infra', 'terraform', name)

  def run_check(fail: '', fail_root: '')
    expect(File.executable?(script)).to be(true), 'bin/tf-check is missing or not executable'
    Dir.mktmpdir do |dir|
      log = File.join(dir, 'tools.log')
      env = { 'PATH' => "#{fake_bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", 'FAKE_TOOL_LOG' => log,
              'FAKE_TOOL_FAIL' => fail, 'FAKE_TOOL_FAIL_ROOT' => fail_root }
      stdout, stderr, status = Open3.capture3(env, script, chdir: repo_root)
      calls = File.exist?(log) ? File.readlines(log).map { |line| JSON.parse(line) } : []
      { exit: status.exitstatus, output: stdout + stderr, calls: calls }
    end
  end

  # The directory a call works on: -chdir / --chdir, checkov's -d, or its cwd.
  def target(call)
    args = call['args']
    chdir = args.find { |arg| arg.start_with?('-chdir=', '--chdir=') }&.split('=', 2)&.last
    directory = args[args.index('-d') + 1] if call['tool'] == 'checkov' && args.include?('-d')
    File.expand_path(chdir || directory || '.', call['cwd'])
  end

  # [root, check] in the order they ran, with repeats collapsed.
  def sequence(calls)
    calls.map { |call| [File.basename(target(call)), call['check']] }.chunk_while { |a, b| a == b }.map(&:first)
  end

  it 'runs the checks in order for each root and stops at the first one that fails',
     requirement: 'local-terraform-checks-run-without-aws',
     scenario: 'the-checks-run-in-order-and-stop-at-the-first-failure' do
    roots.each_with_index do |failing_root, root_index|
      checks.each_with_index do |failing, index|
        label = "with #{failing} failing for #{failing_root}"
        result = run_check(fail: failing, fail_root: failing_root)
        expected = roots.first(root_index).product(checks) + [failing_root].product(checks.first(index + 1))

        expect(result[:exit]).not_to eq(0), "tf-check passed #{label}"
        expect(sequence(result[:calls])).to eq(expected), label
        failure_line = result[:output].lines.find { |line| line.include?('failed') }
        expect(failure_line).to include(failing, failing_root), "#{label}: the failure line does not name both"
      end
    end
  end

  it 'passes when every check passes, each one run against the service root and then the shared root',
     requirement: 'local-terraform-checks-run-without-aws',
     scenario: 'all-checks-pass' do
    result = run_check

    expect(result[:exit]).to eq(0), result[:output]
    expect(sequence(result[:calls])).to eq(roots.product(checks))
    expect(result[:calls].map { |call| target(call) }.uniq).to eq(roots.map { |name| root_path(name) })

    inits = result[:calls].select { |call| call['check'] == 'init' }
    expect(inits.size).to eq(2)
    expect(inits.map { |call| call['args'] }).to all(include('-backend=false', '-lockfile=readonly'))
    var_files = roots.to_h do |name|
      tests = result[:calls].select { |call| call['check'] == 'test' && target(call) == root_path(name) }
      [name, tests.map { |call| call['args'].find { |arg| arg.start_with?('-var-file=') } }]
    end
    expect(var_files['greeter-http']).to contain_exactly('-var-file=stage.tfvars', '-var-file=prod.tfvars')
    expect(var_files['shared']).to contain_exactly('-var-file=shared.tfvars')
  end
end
