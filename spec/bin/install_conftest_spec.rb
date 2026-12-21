# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Red tests for the plan-policies change (capability: plan-policies), tasks.md
# 1.3: bin/install-conftest, which installs conftest 0.71.1 after a SHA-256
# check on Linux x86_64 and only looks for conftest on macOS.
#
# The script runs with the stubs of spec/fixtures/policy/bin first on PATH: a
# uname that reports the system FAKE_UNAME_S and machine FAKE_UNAME_M name, and
# a curl that copies FAKE_CURL_ARCHIVE to its --output file or exits with
# FAKE_CURL_EXIT. tar is the real one. Nothing touches the network.
RSpec.describe 'bin/install-conftest' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'install-conftest') }
  let(:stubs) { File.join(repo_root, 'spec', 'fixtures', 'policy', 'bin') }
  let(:pinned_hash) { 'c3f6b2a753bd56e377a1e51a95ae3e057f926f2e9139f7d5b5dfbbaf810f7985' }

  def expect_script
    expect(File.exist?(script)).to be(true), 'bin/install-conftest is missing'
  end

  # An archive that holds an executable conftest and two members that must never
  # be unpacked, `other` and `curl`.
  def build_archive(dir)
    source = File.join(dir, 'archive-source')
    FileUtils.mkdir_p(source)
    { 'conftest' => "#!/bin/sh\necho conftest\n", 'other' => "other\n",
      'curl' => "#!/bin/sh\nexit 99\n" }.each do |name, text|
      File.write(File.join(source, name), text)
      File.chmod(0o755, File.join(source, name))
    end
    archive = File.join(dir, 'conftest_0.71.1_Linux_x86_64.tar.gz')
    _, status = Open3.capture2e('tar', '-czf', archive, '-C', source, 'conftest', 'other', 'curl')
    expect(status.success?).to be(true), 'the fixture archive could not be built'
    archive
  end

  # Runs the script (or a copy) with RbConfig.ruby, a sealed environment and the
  # stubs on PATH. env entries with a nil value are left out.
  def run_script(dir, path: script, env: {}, extra_path: [])
    runner = File.join(dir, 'runner')
    FileUtils.mkdir_p(runner)
    base = { 'PATH' => ([stubs] + extra_path + %w[/usr/bin /bin]).join(':'), 'HOME' => dir, 'RUNNER_TEMP' => runner,
             'GITHUB_PATH' => File.join(dir, 'github_path'), 'FAKE_CURL_LOG' => File.join(dir, 'curl.log') }
    stdout, stderr, status = Open3.capture3(base.merge(env), RbConfig.ruby, path, unsetenv_others: true)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr, runner: runner,
      conftest_dir: File.join(runner, 'conftest'), github_path: base['GITHUB_PATH'], curl_log: base['FAKE_CURL_LOG'] }
  end

  def children(path) = Dir.exist?(path) ? Dir.children(path) : []

  it 'pins the version and the hash, limits curl and reads no pinned value from the environment',
     requirement: 'bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check',
     scenario: 'the-script-pins-the-version-and-the-hash' do
    expect_script
    text = File.read(script)

    expect(File.executable?(script)).to be(true), 'bin/install-conftest is not executable'
    expect(text.scan(pinned_hash).size).to eq(1)
    expect(text).to include('https://github.com/open-policy-agent/conftest/releases/download/')
    expect(text).to match(/\b0\.71\.1\b/)
    expect(text).to include('Linux_x86_64.tar.gz')
    expect(text).not_to match(/latest/i)
    ['--fail', '--proto', '--proto-redir', '--max-time', '--max-filesize'].each do |flag|
      expect(text).to match(/#{Regexp.escape(flag)}\b/), "curl is not called with #{flag}"
    end
    expect(text).to match(/--proto['",\s]+=https/)
    expect(text).to match(/--proto-redir['",\s]+=https/)
    reads = text.scan(/ENV(?:\.fetch|\.key\?|\.dig)?\s*[(\[]\s*['"]([A-Za-z_]+)['"]/).flatten.uniq
    expect(reads - %w[RUNNER_TEMP GITHUB_PATH PATH]).to eq([]), "reads #{reads} from the environment"
  end

  it 'unpacks a matching archive into a clean directory and puts it on PATH',
     requirement: 'bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check',
     scenario: 'a-matching-archive-is-unpacked-and-put-on-path' do
    expect_script
    Dir.mktmpdir do |dir|
      archive = build_archive(dir)
      fixture_hash = Digest::SHA256.file(archive).hexdigest
      patched = File.join(dir, 'install-conftest')
      File.write(patched, File.read(script).sub(pinned_hash, fixture_hash))
      conftest_dir = File.join(dir, 'runner', 'conftest')
      FileUtils.mkdir_p(conftest_dir)
      File.write(File.join(conftest_dir, 'conftest'), 'stale')
      File.symlink('/etc/hosts', File.join(conftest_dir, 'extra'))

      result = run_script(dir, path: patched, env: { 'FAKE_CURL_ARCHIVE' => archive })

      expect(result[:exit]).to eq(0), "#{result[:stdout]}#{result[:stderr]}"
      expect(children(conftest_dir)).to eq(['conftest'])
      installed = File.join(conftest_dir, 'conftest')
      expect(File.symlink?(installed)).to be(false)
      expect(File.executable?(installed)).to be(true)
      expect(File.read(installed)).to eq("#!/bin/sh\necho conftest\n")
      expect(File.read(result[:github_path])).to eq("#{result[:conftest_dir]}\n")
      expect([result[:stdout], result[:stderr]]).to eq(['', ''])
    end
  end

  it 'fails on a checksum mismatch before anything is unpacked',
     requirement: 'bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check',
     scenario: 'a-mismatch-fails-before-anything-is-unpacked' do
    expect_script
    Dir.mktmpdir do |dir|
      result = run_script(dir, env: { 'FAKE_CURL_ARCHIVE' => build_archive(dir) })

      expect(result[:exit]).to eq(1)
      expect(result[:stdout]).to eq("::error::the conftest archive does not match its pinned SHA-256\n")
      expect(children(result[:conftest_dir])).to eq([])
      expect(File.exist?(result[:github_path]) ? File.read(result[:github_path]) : '').to eq('')
    end
  end

  it 'fails with a fixed message when the download fails',
     requirement: 'bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check',
     scenario: 'a-failed-download-fails-with-a-fixed-message' do
    expect_script
    Dir.mktmpdir do |dir|
      result = run_script(dir, env: { 'FAKE_CURL_EXIT' => '22' })

      expect(result[:exit]).to eq(1)
      expect(result[:stdout]).to eq("::error::the conftest archive could not be downloaded\n")
      expect(children(result[:conftest_dir])).to eq([])
      expect(File.exist?(result[:github_path])).to be(false)
    end
  end

  it 'only checks that conftest is on PATH on macOS',
     requirement: 'bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check',
     scenario: 'on-macos-it-only-checks-that-conftest-is-on-path' do
    expect_script
    Dir.mktmpdir do |dir|
      with_conftest = File.join(dir, 'with-conftest')
      FileUtils.mkdir_p(with_conftest)
      File.write(File.join(with_conftest, 'conftest'), "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, File.join(with_conftest, 'conftest'))

      found = run_script(dir, env: { 'FAKE_UNAME_S' => 'Darwin' }, extra_path: [with_conftest])
      expect(found[:exit]).to eq(0), "#{found[:stdout]}#{found[:stderr]}"
      expect([found[:stdout], found[:stderr]]).to eq(['', ''])

      missing = run_script(dir, env: { 'FAKE_UNAME_S' => 'Darwin' })
      expect(missing[:exit]).to eq(1)
      expect(missing[:stderr]).to eq("bin/install-conftest: conftest is not on PATH; run: brew install conftest\n")

      [found, missing].each do |result|
        expect(File.exist?(result[:curl_log])).to be(false), 'curl was called'
        expect(children(result[:runner])).to eq([])
        expect(File.exist?(result[:github_path])).to be(false)
      end
    end
  end

  it 'fails on an unsupported system and on a missing runner variable',
     requirement: 'bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check',
     scenario: 'an-unsupported-system-or-a-missing-runner-variable-fails' do
    expect_script
    unsupported = "bin/install-conftest: only Linux x86_64 and macOS are supported\n"
    missing = "bin/install-conftest: RUNNER_TEMP and GITHUB_PATH must be set\n"
    cases = [
      [{ 'FAKE_UNAME_M' => 'aarch64' }, unsupported],
      [{ 'FAKE_UNAME_S' => 'FreeBSD' }, unsupported],
      [{ 'RUNNER_TEMP' => nil }, missing],
      [{ 'GITHUB_PATH' => nil }, missing]
    ]
    cases.each do |env, message|
      Dir.mktmpdir do |dir|
        result = run_script(dir, env: env)

        expect(result[:exit]).to eq(1), "#{env}: exit #{result[:exit]}"
        expect(result[:stderr]).to eq(message), "#{env}: #{result[:stderr]}"
        expect(File.exist?(result[:curl_log])).to be(false), "#{env}: curl was called"
      end
    end
  end
end
