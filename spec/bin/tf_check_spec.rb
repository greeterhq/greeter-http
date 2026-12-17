# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the adopt-terraform change (capability: terraform-stack).
#
# bin/tf-check (design.md D10) runs from the repo root with
# spec/fixtures/tf_check/bin first on PATH: fake terraform, tflint and checkov
# that log each call and fail when told to. Nothing real runs.
RSpec.describe 'bin/tf-check' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-check') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'tf_check', 'bin') }
  let(:tf_root) { File.join(repo_root, 'infra', 'terraform', 'greeter-http') }
  let(:checks) { %w[fmt init validate tflint checkov test] }

  def run_check(fail: '')
    expect(File.executable?(script)).to be(true), 'bin/tf-check is missing or not executable'
    Dir.mktmpdir do |dir|
      log = File.join(dir, 'tools.log')
      env = { 'PATH' => "#{fake_bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", 'FAKE_TOOL_LOG' => log,
              'FAKE_TOOL_FAIL' => fail }
      stdout, stderr, status = Open3.capture3(env, script, chdir: repo_root)
      calls = File.exist?(log) ? File.readlines(log).map { |line| JSON.parse(line) } : []
      { exit: status.exitstatus, output: stdout + stderr, calls: calls }
    end
  end

  # The checks in the order they ran, with repeats of one check collapsed.
  def sequence(calls) = calls.map { |call| call['check'] }.chunk_while { |a, b| a == b }.map(&:first)

  # The directory a call works on: -chdir / --chdir, checkov's -d, or its cwd.
  def target(call)
    args = call['args']
    chdir = args.find { |arg| arg.start_with?('-chdir=', '--chdir=') }&.split('=', 2)&.last
    directory = args[args.index('-d') + 1] if call['tool'] == 'checkov' && args.include?('-d')
    File.expand_path(chdir || directory || '.', call['cwd'])
  end

  it 'runs the checks in order and stops at the first one that fails',
     requirement: 'local-terraform-checks-run-without-aws',
     scenario: 'the-checks-run-in-order-and-stop-at-the-first-failure' do
    checks.each_with_index do |failing, index|
      result = run_check(fail: failing)

      expect(result[:exit]).not_to eq(0), "tf-check passed although #{failing} failed"
      expect(sequence(result[:calls])).to eq(checks.first(index + 1)), "with #{failing} failing"
      expect(result[:output]).to include(failing)
    end
  end

  it 'passes when every check passes, each one run against the root',
     requirement: 'local-terraform-checks-run-without-aws',
     scenario: 'all-checks-pass' do
    result = run_check

    expect(result[:exit]).to eq(0), result[:output]
    expect(sequence(result[:calls])).to eq(checks)
    expect(result[:calls].map { |call| target(call) }).to all(eq(tf_root))

    init = result[:calls].find { |call| call['check'] == 'init' }
    expect(init['args']).to include('-backend=false', '-lockfile=readonly')
    tests = result[:calls].select { |call| call['check'] == 'test' }
    expect(tests.map { |call| call['args'].find { |arg| arg.start_with?('-var-file=') } })
      .to contain_exactly('-var-file=stage.tfvars', '-var-file=prod.tfvars')
  end
end
