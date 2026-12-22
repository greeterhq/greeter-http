# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the release-safety change (capability: terraform-deploy),
# requirement "Release mode of the plan gate allows only release-safe changes".
#
# In release mode an aws_lambda_function update passes only when every known
# changed attribute is source_code_hash, filename or computed by the provider,
# and every unknown attribute is computed by the provider. Any other function
# change exits 1 with a line ending ": settings change only through apply on
# merge (runbook)". Plans are copies of
# spec/fixtures/tf_plan/release-code-update.json. The examples without a
# scenario tag are the checks of design.md (D2 and findings 6 and 7) and the
# guard that the other modes are unchanged.
RSpec.describe 'bin/tf-plan-check --release, function updates' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'tf-plan-check') }
  let(:fixtures) { File.join(repo_root, 'spec', 'fixtures', 'tf_plan') }
  let(:function) { 'module.api.aws_lambda_function.this' }
  let(:suffix) { ': settings change only through apply on merge (runbook)' }
  let(:computed) do
    %w[arn invoke_arn last_modified qualified_arn qualified_invoke_arn response_streaming_invoke_arn
       signing_job_arn signing_profile_version_arn source_code_size version code_sha256]
  end

  def fresh_plan = JSON.parse(File.read(File.join(fixtures, 'release-code-update.json')))

  def run_script(plan, *flags)
    expect(File.executable?(script)).to be(true), 'bin/tf-plan-check is missing or not executable'
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'plan.json')
      File.write(path, JSON.generate(plan))
      stdout, stderr, status = Open3.capture3(script, *flags, path)
      { exit: status.exitstatus, stdout: stdout, stderr: stderr }
    end
  end

  def run_gate(plan) = run_script(plan, '--release')

  def entry(plan, address)
    plan['resource_changes'].find { |change| change['address'] == address } || raise("no #{address} in the fixture")
  end

  # Merges before:, after: and unknown: into the entry's change.
  def update(plan, address, before: {}, after: {}, unknown: {})
    change = entry(plan, address)['change']
    change['actions'] = ['update']
    change['before'] = change['before'].merge(before)
    change['after'] = change['after'].merge(after)
    change['after_unknown'] = change['after_unknown'].merge(unknown)
    plan
  end

  def line_for(text, address) = text.lines.find { |line| line.include?(address) }

  it 'passes unknown computed attributes of a code update, and nested entries that hold nothing unknown',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'unknown-computed-attributes-of-a-code-update-pass' do
    unknown = computed.to_h { |name| [name, true] }
    unknown['architectures'] = [false]
    unknown['ephemeral_storage'] = [{}]
    result = run_gate(update(fresh_plan, function, unknown: unknown))

    expect(result[:exit]).to eq(0), result[:stderr]
    line = line_for(result[:stdout], function)
    expect(line).to include('update', 'filename', 'source_code_hash')
    expect(line).not_to include('known after apply')
    expect(result[:stderr]).to eq('')
  end

  it 'passes a known change of computed attributes and lists their names',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'a-known-change-of-a-computed-attribute-passes' do
    plan = update(fresh_plan, function, before: { 'source_code_size' => 100, 'code_sha256' => 'old-hash' },
                                        after: { 'source_code_size' => 200, 'code_sha256' => 'new-hash' })
    result = run_gate(plan)

    expect(result[:exit]).to eq(0), result[:stderr]
    expect(line_for(result[:stdout], function)).to include('update', 'filename', 'source_code_hash',
                                                           'source_code_size', 'code_sha256')
  end

  it 'fails a function setting change, naming the setting and not the code attributes',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'a-function-setting-change-fails' do
    settings = {
      'memory_size' => [256, 512],
      'timeout' => [3, 10],
      'environment' => [[{ 'variables' => { 'A' => '1' } }], [{ 'variables' => { 'A' => '2' } }]],
      'layers' => [[], ['layer-one']]
    }

    settings.each do |name, (before, after)|
      result = run_gate(update(fresh_plan, function, before: { name => before }, after: { name => after }))

      expect(result[:exit]).to eq(1), "#{name}: expected exit 1, got #{result[:exit]}"
      line = line_for(result[:stderr], function)
      expect(line).not_to be_nil, "#{name}: no stderr line names #{function}"
      expect(line).to include('update', name)
      expect(line).not_to include('source_code_hash', 'filename')
      expect(line.chomp).to end_with(suffix)
      expect(result[:stderr]).not_to include('apply from main first')
    end
  end

  it 'fails an unknown function setting and names it as known after apply',
     requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
     scenario: 'an-unknown-function-setting-fails' do
    result = run_gate(update(fresh_plan, function, unknown: { 'layers' => true }))

    expect(result[:exit]).to eq(1)
    line = line_for(result[:stderr], function)
    expect(line).not_to be_nil, "no stderr line names #{function}"
    expect(line).to include('layers (known after apply)')
    expect(line.chomp).to end_with(suffix)
  end

  # --- Checks of design.md D2 and findings 6 and 7; not OpenSpec scenarios -----

  it 'fails an unknown source_code_hash, which the provider does not compute' do
    result = run_gate(update(fresh_plan, function, unknown: { 'source_code_hash' => true }))

    expect(result[:exit]).to eq(1)
    expect(line_for(result[:stderr], function)).to include('source_code_hash (known after apply)')
  end

  it 'fails a restore-shaped plan: the last good zip plus a function setting that changed since' do
    plan = update(fresh_plan, function, before: { 'memory_size' => 512 }, after: { 'memory_size' => 256 })
    result = run_gate(plan)

    expect(result[:exit]).to eq(1)
    expect(line_for(result[:stderr], function)).to include('memory_size')
    expect(result[:stdout]).not_to include("#{function}: update")
  end

  it 'prints an attribute name from the plan as one line with no control character and no leading ::' do
    ["memory_size\n::error::x", "```\e[31mred", "a\r::warning::y"].each do |name|
      plan = update(fresh_plan, function, before: { name => 1 }, after: { name => 2 })
      result = run_gate(plan)

      expect(result[:exit]).to eq(1), "#{name.inspect}: expected exit 1"
      lines = result[:stderr].lines
      expect(lines.size).to eq(1), "#{name.inspect}: stderr has #{lines.size} lines"
      expect(lines.first.chomp).not_to match(/[[:cntrl:]]/)
      expect(lines.first).not_to start_with('::')
      expect(lines.first.chomp).to end_with(suffix)
    end
  end

  it 'lists only the code attributes and the eleven computed names on a passing function line' do
    before = computed.to_h { |name| [name, "old-#{name}"] }
    after = computed.to_h { |name| [name, "new-#{name}"] }
    known = { 'last_modified' => false, 'qualified_arn' => false, 'version' => false }
    result = run_gate(update(fresh_plan, function, before: before, after: after, unknown: known))

    expect(result[:exit]).to eq(0), result[:stderr]
    names = line_for(result[:stdout], function).chomp.split(': update ', 2).last.split(', ')
    expect(names).to include('source_code_hash', 'filename', *computed)
    expect(names - %w[source_code_hash filename] - computed).to eq([])
  end

  it 'matches computed names exactly: a name that only starts with one fails, known or unknown' do
    known = update(fresh_plan, function, before: { 'version_x' => 1 }, after: { 'version_x' => 2 })
    unknown = update(fresh_plan, function, unknown: { 'arn2' => true })

    { known => 'version_x', unknown => 'arn2 (known after apply)' }.each do |plan, shown|
      result = run_gate(plan)

      expect(result[:exit]).to eq(1), "#{shown}: expected exit 1"
      expect(line_for(result[:stderr], function)).to include(shown)
    end
  end

  # The adoption, shared and pull request modes are not touched by the change.
  it 'gives the same output as before in the adoption, shared and pull request modes' do
    release = File.join(fixtures, 'release-code-update.json')
    hash_line = "plan-check: lambda source_code_hash Z9yX8wV7uT6sR5qP4oN3mL2kJ1iH0gF9eD8cB7aA6zY=\n"
    cases = {
      [[], 'import-only.json'] => [0, "plan-check: import 33, add 0, change 0, destroy 0\n", ''],
      [[], 'release-code-update.json'] =>
        [0, "plan-check: import 0, add 0, change 1, destroy 0\n#{hash_line}", ''],
      [['--shared'], 'shared-adoption.json'] => [0, "plan-check: import 4, add 2, change 2, destroy 0\n", ''],
      [['--shared'], 'release-code-update.json'] =>
        [1, "plan-check: import 0, add 0, change 1, destroy 0\n",
         "#{function}: update filename, source_code_hash, last_modified (known after apply), " \
         "qualified_arn (known after apply), version (known after apply)\n"]
    }

    cases.each do |(flags, name), (code, out, err)|
      result = run_script(JSON.parse(File.read(File.join(fixtures, name))), *flags)

      expect(result).to eq({ exit: code, stdout: out, stderr: err }), "#{flags.join(' ')} #{name}"
    end
    pull = run_script(JSON.parse(File.read(release)), '--pull-request')
    expect(pull[:exit]).to eq(0)
    expect(pull[:stdout]).to eq("plan-check: import 0, add 0, change 1, destroy 0\n#{function}: update filename, " \
                                'source_code_hash, last_modified (known after apply), qualified_arn ' \
                                "(known after apply), version (known after apply)\nplan-digest: " \
                                "5b138aec97ac85d55db7197c4a474759d47f82af5e07674e1b37291a090daaa9\n")
  end
end
