# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Red tests for the ci-and-local-tooling change (capability: terraform-stack,
# requirement "Terraform checks keep their data outside the roots"; design.md
# D2 and security review S5, S6).
#
# bin/tf-check runs with spec/fixtures/tf_check/bin first on PATH: fake
# terraform, tflint, checkov and conftest that log each call. The fake
# terraform and tflint also log the TF_DATA_DIR they saw. Nothing real runs, and
# nothing here writes under the repository's own tmp/tf-check: the examples
# that run the script use fake tools, and the one that needs a symbolic link
# builds its own temporary tree.
RSpec.describe 'bin/tf-check data directory' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-check') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'tf_check', 'bin') }
  let(:roots) { %w[greeter-http shared] }

  def read_log(path)
    File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line) } : []
  end

  # The directory a call works on: -chdir / --chdir, or checkov's -d.
  def target(call)
    args = call['args']
    chdir = args.find { |arg| arg.start_with?('-chdir=', '--chdir=') }&.split('=', 2)&.last
    File.expand_path(chdir || '.', call['cwd'])
  end

  # The terraform and tflint calls made for one root.
  def calls_for(calls, root)
    calls.select { |call| %w[terraform tflint].include?(call['tool']) && File.basename(target(call)) == root }
  end

  def run_script(script_path, chdir, dir, extra_env = {})
    log = File.join(dir, 'tools.log')
    conftest_log = File.join(dir, 'conftest.log')
    env = { 'PATH' => "#{fake_bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", 'FAKE_TOOL_LOG' => log,
            'FAKE_CONFTEST_LOG' => conftest_log, 'FAKE_TOOL_FAIL' => '', 'FAKE_TOOL_FAIL_ROOT' => '' }.merge(extra_env)
    stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, script_path, chdir: chdir)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr,
      calls: read_log(log), conftest_calls: read_log(conftest_log) }
  end

  def expected_dir(root) = File.join(File.realpath(repo_root), 'tmp', 'tf-check', root)

  it 'gives each terraform and tflint call the data directory of its root',
     requirement: 'terraform-checks-keep-their-data-outside-the-roots',
     scenario: 'each-terraform-and-tflint-call-has-its-root-s-data-directory' do
    Dir.mktmpdir do |dir|
      result = run_script(script, repo_root, dir)

      expect(result[:exit]).to eq(0), result[:stdout] + result[:stderr]
      roots.each do |root|
        calls = calls_for(result[:calls], root)
        expect(calls.map { |call| call['tool'] }.uniq).to contain_exactly('terraform', 'tflint')
        expect(calls.map { |call| call['tf_data_dir'] }.uniq).to eq([expected_dir(root)]), "root #{root}"
      end
    end
  end

  it 'replaces a TF_DATA_DIR from the caller',
     requirement: 'terraform-checks-keep-their-data-outside-the-roots',
     scenario: 'a-tf-data-dir-from-the-caller-is-replaced' do
    Dir.mktmpdir do |dir|
      callers = File.join(dir, 'callers-data')
      result = run_script(script, repo_root, dir, 'TF_DATA_DIR' => callers)

      expect(result[:exit]).to eq(0), result[:stdout] + result[:stderr]
      seen = result[:calls].select { |call| %w[terraform tflint].include?(call['tool']) }
      expect(seen).not_to be_empty
      expect(seen.map { |call| call['tf_data_dir'] }).not_to include(callers)
      roots.each do |root|
        expect(calls_for(result[:calls], root).map { |call| call['tf_data_dir'] }.uniq).to eq([expected_dir(root)])
      end
    end
  end

  # The tree is a copy of the repository layout in a temporary directory; the
  # script finds it from its own directory, so the link and its target never
  # touch the repository. On macOS the temporary path is behind a link itself,
  # so the paths are compared as real paths.
  it 'refuses a data directory that resolves inside a root',
     requirement: 'terraform-checks-keep-their-data-outside-the-roots',
     scenario: 'a-data-directory-that-resolves-inside-a-root-is-refused' do
    Dir.mktmpdir do |dir|
      tree = File.realpath(dir)
      roots.each { |root| FileUtils.mkdir_p(File.join(tree, 'infra', 'terraform', root)) }
      FileUtils.mkdir_p(File.join(tree, 'bin'))
      FileUtils.cp(script, File.join(tree, 'bin', 'tf-check'))
      cached = File.join(tree, 'infra', 'terraform', 'greeter-http', '.terraform')
      link = File.join(tree, 'tmp', 'tf-check', 'greeter-http')
      FileUtils.mkdir_p([cached, File.dirname(link)])
      File.symlink(cached, link)
      expect(File.realpath(link)).to eq(File.realpath(cached))

      result = run_script(File.join(tree, 'bin', 'tf-check'), tree, dir)

      expect(result[:exit]).to eq(1), "exit #{result[:exit]}: #{result[:stdout]}#{result[:stderr]}"
      expect(result[:stderr]).to eq("tf-check: greeter-http data directory is inside infra/terraform\n")
      expect(result[:calls]).to eq([])
      expect(result[:conftest_calls]).to eq([])
    end
  end

  it 'ignores the check data directories in git',
     requirement: 'terraform-checks-keep-their-data-outside-the-roots',
     scenario: 'the-check-data-directories-are-ignored-by-git' do
    %w[tmp/tf-check/greeter-http/providers/x tmp/tf-check/shared/modules/modules.json].each do |path|
      _out, _err, status = Open3.capture3('git', 'check-ignore', '-q', path, chdir: repo_root)

      expect(status.exitstatus).to eq(0), "#{path} is not ignored by git"
    end
  end
end
