# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'yaml'
require_relative '../support/slo_export_check'

# Red tests for the add-slos change (capability: slo-definitions).
#
# bin/slo-export writes perf/k6/slos.json from docs/slos.yaml. SloExportCheck is
# the comparison the build runs; the stale example runs it on a temporary copy of
# the layout whose YAML has a changed objective.
RSpec.describe 'bin/slo-export' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(root, 'bin', 'slo-export') }
  let(:fixture) { File.join(root, 'spec', 'fixtures', 'slo', 'slos.yaml') }

  def run_export
    expect(File).to exist(script), 'bin/slo-export does not exist yet'
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, '--stdout')
    expect(status.success?).to be(true), stderr
    stdout
  end

  it 'matches the committed perf/k6/slos.json',
     requirement: 'k6-reads-an-export-of-docs-slos-yaml-and-greeter-docs-reads-the-file',
     scenario: 'the-committed-export-matches-docs-slos-yaml' do
    expect(SloExportCheck.call(root: root)).to be_nil
  end

  it 'fails with a message naming bin/slo-export when the objective in the YAML changed',
     requirement: 'k6-reads-an-export-of-docs-slos-yaml-and-greeter-docs-reads-the-file',
     scenario: 'a-stale-export-fails-rspec' do
    expect(File).to exist(script), 'bin/slo-export does not exist yet'
    original = YAML.safe_load_file(fixture)
    changed = File.read(fixture).sub('objective: 300', 'objective: 250')
    expect(changed).not_to eq(File.read(fixture))

    Dir.mktmpdir('slo-export') do |dir|
      %w[bin docs perf/k6].each { |sub| FileUtils.mkdir_p(File.join(dir, sub)) }
      FileUtils.cp(script, File.join(dir, 'bin', 'slo-export'))
      File.write(File.join(dir, 'docs', 'slos.yaml'), changed)
      File.write(File.join(dir, 'perf', 'k6', 'slos.json'), "#{JSON.pretty_generate(original)}\n")

      expect(SloExportCheck.call(root: dir)).to include('bin/slo-export')
    end
  end

  it 'prints identical output on every run, ending with a newline',
     requirement: 'k6-reads-an-export-of-docs-slos-yaml-and-greeter-docs-reads-the-file',
     scenario: 'the-export-is-deterministic' do
    first = run_export
    second = run_export

    expect(first).to eq(second)
    expect(first).to end_with("\n")
    expect(JSON.parse(first)).to include('schema' => 'greeterhq.slos.v1')
  end
end
