# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'shellwords'
require 'tmpdir'
require 'yaml'

# Red tests for trace-pact-examples (tasks 1.2 and 1.3). pact 2.1.2 tags every
# example under spec/pact/ with `pact: true` and leaves it out of a plain rspec
# run, so the `functional` job runs the local pact files in a step of their own
# and merges that trace. These examples read .github/workflows/ci.yml; the last
# one also runs the step's command.
# CI_WORKFLOW points the spec at another file, to prove it can fail.
RSpec.describe 'ci.yml local pact trace' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:workflow) { YAML.safe_load_file(ci_path, aliases: false) }
  let(:functional) { workflow.fetch('jobs').fetch('functional') }
  let(:steps) { functional['steps'] || [] }
  let(:consumers_dir) { File.join(repo_root, 'spec', 'pact', 'consumers') }
  let(:broker_spec) { 'greeter_acceptance_spec.rb' }
  let(:trace_path) { 'tmp/repo-trace-pact.json' }

  def ci_path
    ENV.fetch('CI_WORKFLOW', File.join(repo_root, '.github', 'workflows', 'ci.yml'))
  end

  # The `functional` step that runs the local pact examples (rspec -t pact).
  def pact_step
    steps.find { |step| step['run'].to_s.match?(/rspec\s.*-t\s+pact\b/) } || {}
  end

  def unit_rspec_step
    steps.find do |step|
      run = step['run'].to_s
      run.include?('bundle exec rspec') && !run.include?('spec/integration') && !run.match?(/-t\s+pact\b/)
    end || {}
  end

  def merge_step
    steps.find { |step| step['run'].to_s.include?('bin/merge-repo-trace') } || {}
  end

  def words(step)
    Shellwords.split(step['run'].to_s)
  end

  # Spec files named in the step: every word that ends in .rb.
  def named_files(step)
    words(step).grep(/\.rb\z/)
  end

  it 'adds a failing local pact step between RSpec and the merge',
     requirement: 'ci-publishes-the-trace-on-main-and-weekly',
     scenario: 'the-trace-includes-the-local-pact-examples' do
    step = pact_step
    run = words(step)
    expect(step).not_to be_empty, 'functional has no step that runs rspec -t pact'
    index = steps.index(step)

    aggregate_failures do
      expect(index).to be > steps.index(unit_rspec_step)
      expect(index).to be < steps.index(merge_step)
      expect(run.each_cons(2)).to include(%w[bundle exec], %w[-t pact])
      expect(run.each_cons(2)).to include(%w[--format progress], %w[--format RepoTraceFormatter])
      expect(step.dig('env', 'REPO_TRACE_PATH')).to eq(trace_path)
      expect(step).not_to include('continue-on-error')
      expect(step).not_to include('if')
      expect(step['run']).not_to include('||')
      expect(merge_step['run'].to_s.split).to include(trace_path)
      expect(merge_step['run'].to_s.split.index(trace_path))
        .to be > merge_step['run'].to_s.split.index('tmp/repo-trace-bdd.json')
    end
  end

  it 'gives the local pact step no broker settings and names its files one by one',
     requirement: 'ci-publishes-the-trace-on-main-and-weekly',
     scenario: 'the-trace-step-has-no-broker-settings' do
    step = pact_step
    expect(step).not_to be_empty, 'functional has no step that runs rspec -t pact'
    files = named_files(step)

    aggregate_failures do
      [workflow['env'], functional['env'], step['env']].each do |env|
        expect((env || {}).keys.grep(/\APACT_/)).to be_empty
      end
      expect(YAML.dump(functional)).not_to include('secrets.')
      expect(functional).not_to include('environment')
      expect(files).not_to be_empty
      expect(words(step).grep(/[*?\[{]/)).to be_empty
      expect(files.map { |file| File.basename(file) }).not_to include(broker_spec)
      expect(words(step).map { |word| word.chomp('/') }).not_to include('spec/pact/consumers')
    end
  end

  it 'lists every file in spec/pact/consumers except the broker spec, and no other',
     requirement: 'ci-publishes-the-trace-on-main-and-weekly',
     scenario: 'every-local-pact-spec-is-traced-except-the-broker-spec' do
    step = pact_step
    expect(step).not_to be_empty, 'functional has no step that runs rspec -t pact'
    on_disk = Dir.children(consumers_dir).select { |name| File.file?(File.join(consumers_dir, name)) } - [broker_spec]

    expect(named_files(step)).to match_array(on_disk.map { |name| "spec/pact/consumers/#{name}" })
  end

  it 'writes a trace with no environment values when the step command runs',
     requirement: 'ci-publishes-the-trace-on-main-and-weekly',
     scenario: 'the-local-pact-trace-holds-no-environment-values' do
    step = pact_step
    expect(step).not_to be_empty, 'functional has no step that runs rspec -t pact'
    sentinels = { 'PACT_BROKER_TOKEN' => 'sentinel-pact-token', 'AWS_SECRET_ACCESS_KEY' => 'sentinel-aws-secret',
                  'GITHUB_TOKEN' => 'sentinel-github-token' }

    Dir.mktmpdir('pact-trace') do |dir|
      path = File.join(dir, 'repo-trace-pact.json')
      Open3.capture3(sentinels.merge('REPO_TRACE_PATH' => path), *words(step), chdir: repo_root)
      raw = File.exist?(path) ? File.read(path) : ''
      expect(raw).not_to be_empty, 'the step command wrote no trace file'
      trace = JSON.parse(raw)

      aggregate_failures do
        sentinels.each_value { |value| expect(raw).not_to include(value) }
        expect(trace.keys).to match_array(%w[schema repo sha recorded_at run_id results])
        expect(trace['results']).not_to be_empty
        trace['results'].each do |result|
          expect(result.keys).to match_array(%w[requirement scenario status source location])
        end
      end
    end
  end
end
