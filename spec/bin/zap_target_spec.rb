# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'
require 'yaml'

# Red tests for the add-dast-zap change (capability: dast-release-gate).
#
# bin/zap-target STAGE_URL PROD_URL SOURCE OUT writes a copy of SOURCE whose
# servers is [{url: STAGE_URL}]. It refuses (exit 1, reason on stderr, nothing
# written) a stage URL that is not https, carries credentials, or has the prod
# host, and a SOURCE that points somewhere else.
RSpec.describe 'bin/zap-target' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(root, 'bin', 'zap-target') }
  let(:fixtures) { File.join(root, 'spec', 'fixtures', 'zap') }
  let(:source) { File.join(fixtures, 'openapi.source.yaml') }
  let(:stage_url) { 'https://stage123.execute-api.eu-west-2.amazonaws.com' }
  let(:prod_url) { 'https://prod456.execute-api.eu-west-2.amazonaws.com' }
  let(:out_dir) { Dir.mktmpdir('zap-target') }
  let(:out) { File.join(out_dir, 'tmp', 'openapi.stage.yaml') }

  after { FileUtils.remove_entry(out_dir) }

  def run_target(stage, prod, src, dest)
    expect(File.executable?(script)).to be(true), 'bin/zap-target is missing or not executable'
    stdout, stderr, status = Open3.capture3(script, stage, prod, src, dest)
    { exit: status.exitstatus, stdout: stdout, stderr: stderr }
  end

  def expect_refused(result)
    expect(result[:exit]).to eq(1), result.inspect
    expect(result[:stderr]).not_to be_empty
    expect(File.exist?(out)).to be(false), 'OUT was written although the call was refused'
  end

  describe 'requirement: bin/zap-target writes a copy of the API description that points at dev' do
    it 'writes the stage URL into servers and keeps the paths of SOURCE',
       requirement: 'bin-zap-target-writes-a-copy-of-the-api-description-that-points-at-dev',
       scenario: 'the-dev-url-is-written-into-servers' do
      result = run_target(stage_url, prod_url, source, out)

      expect(result[:exit]).to eq(0), result.inspect
      written = YAML.safe_load_file(out)
      expect(written['servers']).to eq([{ 'url' => stage_url }])
      expect(written['paths']).to eq(YAML.safe_load_file(source)['paths'])
    end

    it 'refuses a stage URL that is not https',
       requirement: 'bin-zap-target-writes-a-copy-of-the-api-description-that-points-at-dev',
       scenario: 'a-non-https-dev-url-is-refused' do
      result = run_target('http://stage.example.com', prod_url, source, out)

      expect(result[:exit]).to eq(1), result.inspect
      expect(result[:stderr]).not_to be_empty
    end

    it 'refuses a stage URL with credentials',
       requirement: 'bin-zap-target-writes-a-copy-of-the-api-description-that-points-at-dev',
       scenario: 'a-dev-url-with-credentials-is-refused' do
      result = run_target('https://user:pw@stage.example.com', prod_url, source, out)

      expect(result[:exit]).to eq(1), result.inspect
      expect(result[:stderr]).not_to be_empty
    end

    it 'refuses a SOURCE with servers on an operation, and a SOURCE with a remote $ref',
       requirement: 'bin-zap-target-writes-a-copy-of-the-api-description-that-points-at-dev',
       scenario: 'a-source-that-points-elsewhere-is-refused' do
      nested = run_target(stage_url, prod_url, File.join(fixtures, 'openapi.nested-servers.yaml'), out)
      expect_refused(nested)

      remote = run_target(stage_url, prod_url, File.join(fixtures, 'openapi.remote-ref.yaml'), out)
      expect_refused(remote)
    end

    it 'writes nothing, and leaves an existing OUT unchanged, when it refuses',
       requirement: 'bin-zap-target-writes-a-copy-of-the-api-description-that-points-at-dev',
       scenario: 'nothing-is-written-on-refusal' do
      fresh = File.join(out_dir, 'fresh.yaml')
      existing = File.join(out_dir, 'existing.yaml')
      File.write(existing, "before: true\n")

      non_https = run_target('http://stage.example.com', prod_url, source, fresh)
      same_host = run_target(prod_url, prod_url, source, existing)

      expect(non_https[:exit]).to eq(1), non_https.inspect
      expect(same_host[:exit]).to eq(1), same_host.inspect
      expect(File.exist?(fresh)).to be(false)
      expect(File.read(existing)).to eq("before: true\n")
    end
  end

  describe 'requirement: ZAP never targets the prod stage' do
    it 'refuses a stage URL whose host is the prod host, and writes nothing',
       requirement: 'zap-never-targets-the-prod-stage',
       scenario: 'the-prod-host-is-refused' do
      result = run_target(prod_url, prod_url, source, out)

      expect_refused(result)
    end

    it 'refuses the prod host written in another letter case or with a trailing dot',
       requirement: 'zap-never-targets-the-prod-stage',
       scenario: 'the-same-host-written-differently-is-still-refused' do
      upper = run_target('https://PROD456.execute-api.eu-west-2.amazonaws.com', prod_url, source, out)
      dotted = run_target('https://prod456.execute-api.eu-west-2.amazonaws.com.', prod_url, source, out)

      expect(upper[:exit]).to eq(1), upper.inspect
      expect(dotted[:exit]).to eq(1), dotted.inspect
      expect(upper[:stderr]).not_to be_empty
      expect(dotted[:stderr]).not_to be_empty
      expect(File.exist?(out)).to be(false)
    end
  end
end
