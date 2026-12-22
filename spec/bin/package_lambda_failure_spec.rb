# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'fileutils'
require 'open3'
require 'tmpdir'

# Red tests for the release-safety change (capability: terraform-cutover),
# requirement "The Lambda package is built from the release artifact".
#
# A failure the script raises itself prints one line `Error: package-lambda:
# <message>` on stderr and exits 1, so the Error: filter of plan.yml and
# apply.yml shows it. Lines that a child process prints (gh, tar) are not
# counted: only lines that start with `package-lambda:` or `Error:
# package-lambda:` are the script's own. The examples without a scenario tag
# are the checks of design.md D3 and finding 8. bin/package-lambda runs as a
# subprocess with the fake gh of spec/fixtures/package_lambda/bin, as in
# spec/bin/package_lambda_spec.rb. No network and no AWS.
RSpec.describe 'bin/package-lambda failures' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'package-lambda') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'package_lambda', 'bin') }
  let(:tag) { 'v0.5.32' }
  let(:tarball) { "greeter-http-#{tag}.tar.gz" }
  let(:dir) { Dir.mktmpdir }
  let(:assets) { File.join(dir, 'assets') }
  let(:out_zip) { File.join(dir, 'out', 'function.zip') }

  after { FileUtils.remove_entry(dir) }

  def run_package(tag_argument = tag, out = out_zip)
    expect(File.executable?(script)).to be(true), 'bin/package-lambda is missing or not executable'
    FileUtils.mkdir_p(File.dirname(out_zip))
    env = { 'PATH' => "#{fake_bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}",
            'FAKE_GH_LOG' => File.join(dir, 'gh.log'), 'FAKE_GH_ASSETS' => assets,
            'FAKE_BUILD_LOG' => File.join(dir, 'build.log') }
    stdout, stderr, status = Open3.capture3(env, script, tag_argument, out, chdir: dir)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr }
  end

  # Builds the release tarball and its .sha256. Names in hostile are extra
  # files under the top folder, with text a release could carry.
  def publish_tarball(with_function: true, checksum: nil, hostile: [])
    source = File.join(dir, 'release')
    top = File.join(source, "greeter-http-#{tag}")
    FileUtils.mkdir_p(File.join(top, '.aws-sam', 'build'))
    if with_function
      function = File.join(top, '.aws-sam', 'build', 'GreeterFunction')
      FileUtils.mkdir_p(function)
      File.write(File.join(function, 'lambda_function.rb'), "# handler\n")
    end
    hostile.each { |name| File.write(File.join(top, name), "x\n") }
    FileUtils.mkdir_p(assets)
    _out, status = Open3.capture2e('tar', '-czf', File.join(assets, tarball), '-C', source, "greeter-http-#{tag}")
    raise 'tar failed' unless status.success?

    write_checksum(tarball, checksum)
  end

  def write_checksum(name, checksum = nil)
    digest = checksum || Digest::SHA256.file(File.join(assets, name)).hexdigest
    File.write(File.join(assets, "#{name}.sha256"), "#{digest}  #{name}\n")
  end

  def reset_release
    FileUtils.rm_rf(assets)
    FileUtils.rm_rf(File.join(dir, 'release'))
  end

  # The lines the script itself wrote: the old and the new form of its prefix.
  def own_lines(result) = result[:stderr].lines.grep(/\A(?:Error: )?package-lambda:/)

  it 'prints one Error line on stderr and nothing on stdout for a malformed tag, a bad checksum and a missing asset',
     :aggregate_failures,
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'a-failure-prints-one-error-line' do
    cases = {
      'a malformed tag' => -> { run_package('v0.5') },
      'a checksum mismatch' => lambda {
        publish_tarball(checksum: '0' * 64)
        run_package
      },
      'a release with neither asset' => lambda {
        FileUtils.mkdir_p(assets)
        run_package
      }
    }

    cases.each do |label, action|
      reset_release
      result = action.call

      expect(result[:exit]).to eq(1), "#{label}: expected exit 1, got #{result[:exit]}"
      expect(result[:stdout]).to eq(''), "#{label}: stdout is not empty"
      expect(result[:stderr].lines.size).to eq(1), "#{label}: stderr is #{result[:stderr].inspect}"
      expect(result[:stderr]).to match(/\AError: package-lambda: \S.*\n\z/), label
    end
  end

  # --- Checks of design.md D3 and finding 8; not OpenSpec scenarios -----------

  it 'keeps the success line as it is and prints no Error line' do
    publish_tarball
    result = run_package

    hash = Digest::SHA256.base64digest(File.binread(out_zip))
    expect(result[:exit]).to eq(0), result[:stderr]
    expect(result[:stdout]).to eq("package-lambda: #{out_zip} source_code_hash #{hash}\n")
    expect(result[:stderr].lines.grep(/\AError:/)).to eq([])
  end

  it 'prints a failure line that the Error: filter of plan.yml and apply.yml keeps' do
    FileUtils.mkdir_p(assets)
    result = run_package
    patterns = %w[plan.yml apply.yml].flat_map do |name|
      text = File.read(File.join(repo_root, '.github', 'workflows', name))
      text.scan(/grep -E '([^']*Error:[^']*)'/).flatten.uniq
    end

    expect(patterns).not_to be_empty, 'no grep -E pattern for Error: lines in plan.yml or apply.yml'
    patterns.each do |pattern|
      kept = result[:stderr].lines.grep(Regexp.new(pattern))
      expect(kept.size).to eq(1), "the filter #{pattern.inspect} keeps #{kept.size} lines of the failure"
    end
  end

  # Finding 8: whatever the release holds, a message is one line of printable
  # ASCII, shows nothing from the release's contents, and starts with Error:.
  it 'prints for every failure it raises one printable line that holds nothing from the release contents',
     :aggregate_failures do
    hostile = ["::error::x\u0001evil", "evil\u001b[31m"]
    cases = {
      'a malformed tag' => [-> {}, ['v1;evil']],
      'an output path that is not a zip' => [-> { publish_tarball }, [tag, File.join(dir, 'out.txt')]],
      'a release with neither asset' => [-> { FileUtils.mkdir_p(assets) }, []],
      'a checksum mismatch' => [-> { publish_tarball(checksum: '0' * 64, hostile: hostile) }, []],
      'a tarball without the function' => [-> { publish_tarball(with_function: false, hostile: hostile) }, []],
      'a tarball tar cannot read' => [lambda {
        FileUtils.mkdir_p(assets)
        File.binwrite(File.join(assets, tarball), "not a tarball ::error::x\n")
        write_checksum(tarball)
      }, []],
      'a zip release without its checksum' => [lambda {
        FileUtils.mkdir_p(assets)
        File.binwrite(File.join(assets, "greeter-http-#{tag}.zip"), 'PK')
      }, []]
    }

    cases.each do |label, (setup, arguments)|
      reset_release
      setup.call
      result = run_package(*arguments)

      expect(result[:exit]).to eq(1), "#{label}: expected exit 1, got #{result[:exit]}"
      expect(own_lines(result).size).to eq(1), "#{label}: #{own_lines(result).size} lines of the script"
      line = own_lines(result).first
      expect(line).to match(/\AError: package-lambda: [\x20-\x7E]+\n\z/), "#{label}: #{line.inspect}"
      expect(line).not_to include('::'), "#{label}: #{line.inspect}"
      expect(line).not_to include('evil'), "#{label}: #{line.inspect}"
    end
  end
end
