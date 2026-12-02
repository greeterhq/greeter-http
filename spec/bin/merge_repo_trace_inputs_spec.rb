# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Red tests for trace-pact-examples (task 1.1): bin/merge-repo-trace takes two
# or more inputs, so the CI `functional` job can merge the RSpec, Cucumber and
# local pact traces. Runs the script as a subprocess, as the CI job does.
RSpec.describe 'bin/merge-repo-trace with more than two inputs' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'merge-repo-trace') }
  let(:workdir) { Dir.mktmpdir('merge-repo-trace-inputs') }
  let(:out_path) { File.join(workdir, 'repo-trace.json') }
  let(:spec_path) { File.join(workdir, 'repo-trace-spec.json') }
  let(:bdd_path) { File.join(workdir, 'repo-trace-bdd.json') }
  let(:pact_path) { File.join(workdir, 'repo-trace-pact.json') }
  let(:sha) { 'a' * 40 }

  let(:rspec_result) do
    { 'requirement' => 'the-api-is-described-by-openapi-yaml', 'scenario' => 'the-request-is-described',
      'status' => 'passed', 'source' => 'rspec', 'location' => 'spec/openapi_description_spec.rb:20' }
  end
  let(:cucumber_result) do
    { 'requirement' => 'greet-a-guest-and-return-a-running-count', 'scenario' => 'first-greeting-for-a-new-guest',
      'status' => 'failed', 'source' => 'cucumber', 'location' => 'features/greeting_counter.feature:13' }
  end
  let(:pact_result) do
    { 'requirement' => 'verification-touches-no-aws-service', 'scenario' => 'no-aws-credentials-or-endpoint',
      'status' => 'passed', 'source' => 'rspec', 'location' => 'spec/pact/consumers/local_verification_spec.rb:111' }
  end

  after { FileUtils.remove_entry(workdir) }

  def document(results, **fields)
    { 'schema' => 'greeterhq.repo-trace.v1', 'repo' => 'greeter-http', 'sha' => sha,
      'recorded_at' => '2026-11-18T10:00:00Z', 'run_id' => '123', 'results' => results }
      .merge(fields.transform_keys(&:to_s))
  end

  def write_trace(path, doc)
    File.write(path, JSON.generate(doc))
    path
  end

  def run_merge(*inputs)
    Open3.capture3(RbConfig.ruby, script, out_path, *inputs)
  end

  describe 'three inputs',
           requirement: 'the-rspec-and-cucumber-traces-merge-into-one-trace',
           scenario: 'merge-combines-more-than-two-traces' do
    it 'combines disjoint traces and refuses a result shared by the first and third', :aggregate_failures do
      write_trace(spec_path, document([rspec_result], recorded_at: '2026-11-18T10:01:00Z'))
      write_trace(bdd_path, document([cucumber_result], recorded_at: '2026-11-18T10:07:00Z'))
      write_trace(pact_path, document([pact_result], recorded_at: '2026-11-18T10:03:00Z'))

      _out, err, status = run_merge(spec_path, bdd_path, pact_path)

      expect([status.success?, err]).to eq([true, ''])
      expect(JSON.parse(File.read(out_path)))
        .to eq(document([cucumber_result, pact_result, rspec_result], recorded_at: '2026-11-18T10:07:00Z'))

      FileUtils.rm_f(out_path)
      write_trace(pact_path, document([pact_result, rspec_result]))
      _out, err, status = run_merge(spec_path, bdd_path, pact_path)

      expect(status).not_to be_success
      expect(err).to include(rspec_result['requirement'], rspec_result['location'])
      expect(File).not_to exist(out_path)
    end
  end

  describe 'the minimum of two inputs' do
    it 'refuses a single input and writes nothing', :aggregate_failures do
      write_trace(spec_path, document([rspec_result]))

      _out, _err, status = run_merge(spec_path)

      expect(status).not_to be_success
      expect(File).not_to exist(out_path)
    end
  end

  describe 'a malformed third input',
           requirement: 'the-rspec-and-cucumber-traces-merge-into-one-trace',
           scenario: 'merge-rejects-inputs-outside-the-v1-shape' do
    it 'is refused naming the file and field, without echoing the value', :aggregate_failures do
      write_trace(spec_path, document([rspec_result]))
      write_trace(bdd_path, document([cucumber_result]))
      write_trace(pact_path, document([pact_result.merge('status' => 'sentinel-secret-value')]))

      _out, err, status = run_merge(spec_path, bdd_path, pact_path)

      expect(status).not_to be_success
      expect(err).to include(File.basename(pact_path), 'status')
      expect(err).not_to include('sentinel-secret-value')
      expect(File).not_to exist(out_path)
    end
  end
end
