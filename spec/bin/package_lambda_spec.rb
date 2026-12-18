# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'

# Tests for bin/package-lambda (capability: terraform-cutover), from the
# adopt-terraform change and updated by deploy-with-terraform (design.md D6).
#
# bin/package-lambda TAG OUT_ZIP runs as a subprocess with
# spec/fixtures/package_lambda/bin first on PATH: a fake gh that lists and
# serves release assets from a directory, and bundle, sam and gem stand-ins
# that log and fail. A release has the new zip, the older tarball, or neither;
# both are built per example with zip and tar, so no binary fixture is
# committed. No network and no AWS.
RSpec.describe 'bin/package-lambda' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'package-lambda') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'package_lambda', 'bin') }
  let(:tag) { 'v0.5.32' }
  let(:tarball) { "greeter-http-#{tag}.tar.gz" }
  let(:zip_tag) { 'v0.5.33' }
  let(:release_zip) { "greeter-http-#{zip_tag}.zip" }
  let(:function_files) do
    { 'lambda_function.rb' => "# handler\n", 'collector.yaml' => "receivers: {}\n",
      'vendor/bundle/ruby/3.3.0/gems/example/lib/example.rb' => "# gem\n" }
  end

  let(:dir) { Dir.mktmpdir }
  let(:assets) { File.join(dir, 'assets') }
  let(:out_zip) { File.join(dir, 'out', 'function.zip') }
  let(:gh_log) { File.join(dir, 'gh.log') }
  let(:build_log) { File.join(dir, 'build.log') }

  after { FileUtils.remove_entry(dir) }

  # The unpacked release, laid out as ci.yml's "Package versioned Lambda
  # artifact" step builds it: everything under a top folder greeter-http-<tag>/,
  # with the built function and the built template in .aws-sam/build/.
  def write_build(source, with_function)
    top = "greeter-http-#{tag}"
    files = { "#{top}/.aws-sam/build/template.yaml" => "Resources: {}\n" }
    if with_function
      function_files.each { |name, content| files["#{top}/.aws-sam/build/GreeterFunction/#{name}"] = content }
    end
    files.each do |name, content|
      path = File.join(source, name)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, content)
    end
  end

  # Writes the release tarball and its .sha256 into the fake gh's asset directory,
  # as `tar -czf dist/greeter-http-<tag>.tar.gz -C dist greeter-http-<tag>` does.
  def publish_release(with_function: true, checksum: nil)
    source = File.join(dir, 'release')
    write_build(source, with_function)
    FileUtils.mkdir_p(assets)
    _out, status = Open3.capture2e('tar', '-czf', File.join(assets, tarball), '-C', source, "greeter-http-#{tag}")
    raise 'tar failed' unless status.success?

    digest = checksum || Digest::SHA256.file(File.join(assets, tarball)).hexdigest
    File.write(File.join(assets, "#{tarball}.sha256"), "#{digest}  #{tarball}\n")
  end

  # Writes the new release form into the fake gh's asset directory: the zip CI
  # builds (the function at its root) and its .sha256. No tarball.
  def write_files(source, files)
    files.each do |name, content|
      file = File.join(source, name)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, content)
    end
  end

  def publish_zip_release(checksum: nil)
    source = File.join(dir, 'zip-source')
    write_files(source, function_files)
    FileUtils.mkdir_p(assets)
    _out, status = Open3.capture2e('zip', '-q', '-r', '-X', File.join(assets, release_zip), '.', chdir: source)
    raise 'zip failed' unless status.success?

    digest = checksum || Digest::SHA256.file(File.join(assets, release_zip)).hexdigest
    File.write(File.join(assets, "#{release_zip}.sha256"), "#{digest}  #{release_zip}\n")
  end

  def run_package(tag_argument = tag)
    expect(File.executable?(script)).to be(true), 'bin/package-lambda is missing or not executable'
    FileUtils.mkdir_p(File.dirname(out_zip))
    env = { 'PATH' => "#{fake_bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", 'FAKE_GH_LOG' => gh_log,
            'FAKE_GH_ASSETS' => assets, 'FAKE_BUILD_LOG' => build_log }
    stdout, stderr, status = Open3.capture3(env, script, tag_argument, out_zip, chdir: dir)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr, output: stdout + stderr }
  end

  def gh_calls
    File.exist?(gh_log) ? File.readlines(gh_log).map { |line| JSON.parse(line) } : []
  end

  def download_calls = gh_calls.select { |call| call.first(2) == %w[release download] }

  def patterns(call) = call.each_cons(2).filter_map { |flag, value| value if flag == '--pattern' }

  def zip_entries(path)
    listing, status = Open3.capture2('unzip', '-Z1', path)
    raise "unzip failed for #{path}" unless status.success?

    listing.lines.map(&:chomp).reject { |entry| entry.end_with?('/') }
  end

  it 'downloads a tarball-only release and zips the built function at the zip root',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-verified-release-becomes-the-function-zip' do
    publish_release
    result = run_package

    expect(result[:exit]).to eq(0), result[:output]
    expect(download_calls.size).to eq(1)
    call = download_calls.first
    expect(call.first(3)).to eq(['release', 'download', tag])
    expect(call.each_cons(2).to_a).to include(['--repo', 'greeterhq/greeter-http'])
    expect(patterns(call)).to contain_exactly(tarball, "#{tarball}.sha256")
    expect(zip_entries(out_zip)).to match_array(function_files.keys)
  end

  it 'uses a zip release unchanged, downloading only the zip and its checksum',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-zip-release-is-used-unchanged' do
    publish_zip_release
    result = run_package(zip_tag)

    expect(result[:exit]).to eq(0), result[:output]
    expect(download_calls.size).to eq(1)
    expect(download_calls.first.first(3)).to eq(['release', 'download', zip_tag])
    expect(patterns(download_calls.first)).to contain_exactly(release_zip, "#{release_zip}.sha256")
    expect(File.binread(out_zip)).to eq(File.binread(File.join(assets, release_zip)))
  end

  it 'prints the zip hash in the form filebase64sha256 gives',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'the-package-hash-is-printed' do
    publish_release
    result = run_package

    expect(result[:exit]).to eq(0), result[:output]
    expected = Digest::SHA256.base64digest(File.binread(out_zip))
    expect(result[:stdout]).to include("package-lambda: #{out_zip} source_code_hash #{expected}")
  end

  it 'stops on a checksum mismatch of the zip or the tarball and writes no zip',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-checksum-mismatch-stops-packaging' do
    publish_release(checksum: '0' * 64)
    result = run_package

    expect(result[:exit]).not_to eq(0)
    expect(result[:output]).to match(/checksum/i)
    expect(File.exist?(out_zip)).to be(false)

    FileUtils.rm_rf(assets)
    publish_zip_release(checksum: '0' * 64)
    zip_result = run_package(zip_tag)

    expect(zip_result[:exit]).not_to eq(0)
    expect(zip_result[:output]).to match(/checksum/i)
    expect(zip_result[:output]).to include(release_zip)
    expect(File.exist?(out_zip)).to be(false)
  end

  it 'stops when the release has neither the zip nor the tarball, naming both',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-release-with-neither-form-stops-packaging' do
    FileUtils.mkdir_p(assets)
    result = run_package

    expect(result[:exit]).not_to eq(0)
    expect(result[:output]).to include("greeter-http-#{tag}.zip", tarball)
    expect(File.exist?(out_zip)).to be(false)
  end

  it 'stops when the tarball has no built function, without running a build',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-tarball-without-the-built-function-stops-packaging' do
    publish_release(with_function: false)
    result = run_package

    expect(result[:exit]).not_to eq(0)
    expect(result[:output]).to include('.aws-sam/build/GreeterFunction')
    expect(File.exist?(out_zip)).to be(false)
    expect(File.exist?(build_log)).to be(false), "a build tool ran: #{File.exist?(build_log) && File.read(build_log)}"
  end

  it 'rejects a tag that is not v<major>.<minor>.<patch> before calling gh',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-malformed-tag-is-rejected' do
    publish_release
    ['0.5.32', 'v0.5', 'v0.5.32-rc1', 'v0.5.32;id', '--help', ''].each do |bad|
      result = run_package(bad)
      expect(result[:exit]).not_to eq(0), "tag #{bad.inspect} was accepted"
    end
    expect(gh_calls).to eq([])
    expect(File.exist?(out_zip)).to be(false)
  end
end
