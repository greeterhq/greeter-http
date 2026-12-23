# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Red tests for the remove-sam change (design.md D4, issue #66). They verify no
# OpenSpec scenario, so they carry no requirement tag. The script runs as a
# subprocess with stub `aws` and `terraform` first on PATH and no AWS
# credentials; both stubs log their arguments, and `aws` answers only
# `logs filter-log-events`.
RSpec.describe 'perf/cloudwatch_init_duration.rb' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'perf', 'cloudwatch_init_duration.rb') }
  let(:stub_dir) { Dir.mktmpdir('init-duration-stubs') }
  let(:stub_log) { File.join(stub_dir, 'calls.log') }
  let(:events) do
    '{"events":[{"message":"REPORT RequestId: a Duration: 12.0 ms Init Duration: 650.0 ms"},' \
      '{"message":"REPORT RequestId: b Duration: 11.0 ms Init Duration: 700.0 ms"}]}'
  end

  after { FileUtils.remove_entry(stub_dir) }

  def write_stub(name, body)
    path = File.join(stub_dir, name)
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
  end

  # FAKE_TF picks the terraform stub's answer: ok (a name), empty, or fail.
  # Each stub also logs, on a line of its own that `calls` does not match,
  # whether AWS_PROFILE is set in its environment ("<tool>-env profile=set", or
  # "<tool>-env profile=" when it is unset).
  def install_stubs
    write_stub('aws', <<~SH)
      echo "aws-env profile=${AWS_PROFILE+set}" >> "$STUB_LOG"
      echo "aws $*" >> "$STUB_LOG"
      case "$*" in
        *"logs filter-log-events"*) printf '%s' '#{events}' ;;
        *) echo "unexpected aws call: $*" >&2; exit 1 ;;
      esac
    SH
    write_stub('terraform', <<~SH)
      echo "terraform-env profile=${AWS_PROFILE+set}" >> "$STUB_LOG"
      echo "terraform $*" >> "$STUB_LOG"
      case "$FAKE_TF" in
        ok) printf '%s' 'greeter-http-stage-GreeterFunction-tf' ;;
        empty) ;;
        *) echo "terraform failed" >&2; exit 1 ;;
      esac
    SH
  end

  # env: overrides of the stub environment (a nil value unsets the variable).
  def run_script(*args, fake_tf: 'fail', env: {})
    install_stubs
    stub_env = { 'PATH' => "#{stub_dir}:#{ENV.fetch('PATH')}", 'STUB_LOG' => stub_log, 'FAKE_TF' => fake_tf,
                 'AWS_PROFILE' => 'test', 'AWS_REGION' => 'eu-west-2', 'AWS_ACCESS_KEY_ID' => nil,
                 'AWS_SECRET_ACCESS_KEY' => nil, 'AWS_SESSION_TOKEN' => nil, 'STACK' => nil }.merge(env)
    output, status = Open3.capture2e(stub_env, RbConfig.ruby, script, *args, chdir: repo_root)
    [output, status]
  end

  def calls(tool)
    return [] unless File.exist?(stub_log)

    File.readlines(stub_log, chomp: true).grep(/\A#{tool} /)
  end

  # The "<tool>-env profile=..." lines of one stub.
  def env_lines(tool)
    return [] unless File.exist?(stub_log)

    File.readlines(stub_log, chomp: true).grep(/\A#{tool}-env /)
  end

  it 'reads the Init Duration of the function named on the command line', :aggregate_failures do
    output, status = run_script('greeter-http-stage-GreeterFunction-abc')

    expect(status.success?).to be(true), output
    expect(calls('aws')).to contain_exactly(a_string_including(
                                              'logs filter-log-events',
                                              '--log-group-name /aws/lambda/greeter-http-stage-GreeterFunction-abc'
                                            ))
    expect(calls('aws').join("\n")).not_to match(/cloudformation/i)
    expect(calls('terraform')).to be_empty
    expect(output).to include('greeter-http-stage-GreeterFunction-abc', 'cold starts     : 2')
  end

  it 'takes the function name from the root output when no argument is given', :aggregate_failures do
    output, status = run_script(fake_tf: 'ok')

    expect(status.success?).to be(true), output
    expect(calls('terraform')).to eq(['terraform -chdir=infra/terraform/greeter-http output -raw function_name'])
    expect(calls('aws')).to contain_exactly(a_string_including(
                                              '--log-group-name /aws/lambda/greeter-http-stage-GreeterFunction-tf'
                                            ))
  end

  it 'exits 2 with a usage line and calls no aws when terraform fails or prints nothing', :aggregate_failures do
    %w[fail empty].each do |fake_tf|
      output, status = run_script(fake_tf: fake_tf)

      expect(status.exitstatus).to eq(2), "terraform #{fake_tf}: exit #{status.exitstatus}\n#{output}"
      expect(output).to match(/usage/i), "terraform #{fake_tf}: no usage line"
      expect(calls('aws')).to be_empty, "terraform #{fake_tf}: aws was called"
    end
  end

  it 'exits 2 and calls no aws for a function name Lambda would not accept', :aggregate_failures do
    ['bad;name', 'x' * 65].each do |name|
      output, status = run_script(name)

      expect(status.exitstatus).to eq(2), "#{name}: exit #{status.exitstatus}\n#{output}"
      expect(calls('aws')).to be_empty, "#{name}: aws was called"
    end
  end

  it 'has no stack default and no CloudFormation call', :aggregate_failures do
    text = File.read(script)

    expect(text).not_to match(/cloudformation/i)
    expect(text).not_to include('sam-app')
  end

  # ci-and-local-tooling, design.md D4 and security review S10. These verify no
  # OpenSpec scenario, so they carry no requirement or scenario tag.
  describe 'the profile' do
    it 'passes --profile for a set AWS_PROFILE and names it in the header', :aggregate_failures do
      output, status = run_script('greeter-http-stage-GreeterFunction-abc', env: { 'AWS_PROFILE' => 'your-profile' })

      expect(status.success?).to be(true), output
      expect(calls('aws').join("\n")).to include('--profile your-profile')
      expect(output).to include('profile: your-profile')
    end

    it 'passes no --profile and reports default credentials when AWS_PROFILE is unset', :aggregate_failures do
      output, status = run_script('greeter-http-stage-GreeterFunction-abc', env: { 'AWS_PROFILE' => nil })

      expect(status.success?).to be(true), output
      expect(calls('aws')).not_to be_empty
      expect(calls('aws').join("\n")).not_to include('--profile')
      expect(output).to include('profile: default credentials')
    end

    it 'treats an empty AWS_PROFILE as unset, for the aws and the terraform call', :aggregate_failures do
      output, status = run_script(fake_tf: 'ok', env: { 'AWS_PROFILE' => '' })

      expect(status.success?).to be(true), output
      expect(calls('terraform').size).to eq(1)
      expect(calls('aws').size).to eq(1)
      expect(calls('aws').join("\n")).not_to include('--profile')
      expect(output).to include('profile: default credentials')
      expect(env_lines('aws')).to eq(['aws-env profile='])
      expect(env_lines('terraform')).to eq(['terraform-env profile='])
    end

    it 'refuses an AWS_PROFILE or AWS_REGION that starts with a dash or holds a control character',
       :aggregate_failures do
      message = 'perf/cloudwatch_init_duration.rb: AWS_PROFILE and AWS_REGION must not start with "-" ' \
                'or hold a control character'
      [{ 'AWS_PROFILE' => '-x' }, { 'AWS_PROFILE' => "a\nb" }, { 'AWS_REGION' => '-x' }].each do |env|
        FileUtils.rm_f(stub_log)
        output, status = run_script('greeter-http-stage-GreeterFunction-abc', env: env)

        expect(status.exitstatus).to eq(2), "#{env}: exit #{status.exitstatus}\n#{output}"
        expect(output.lines.map(&:chomp)).to include(message), "#{env}: no refusal line\n#{output}"
        expect(calls('aws')).to be_empty, "#{env}: aws was called"
      end
    end
  end
end
