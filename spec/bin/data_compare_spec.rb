# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Red tests for the adopt-terraform change (capability: terraform-cutover).
#
# bin/data-compare BEFORE AFTER (design.md D8) reads two bin/data-snapshot
# files. Exit 0 only when the item count did not drop and every guest sampled
# before has the same count after; one line per difference otherwise.
RSpec.describe 'bin/data-compare' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'data-compare') }
  let(:ada) { 'a' * 64 }
  let(:grace) { 'b' * 64 }
  let(:before) do
    { 'table' => 'greeter-http-stage-GreetingsTable-EXAMPLE', 'item_count' => 100,
      'sample' => { ada => 3, grace => 5 } }
  end

  def compare(before_data, after_data)
    expect(File.executable?(script)).to be(true), 'bin/data-compare is missing or not executable'
    Dir.mktmpdir do |dir|
      before_path = File.join(dir, 'before.json')
      after_path = File.join(dir, 'after.json')
      File.write(before_path, JSON.generate(before_data))
      File.write(after_path, JSON.generate(after_data))
      stdout, stderr, status = Open3.capture3(script, before_path, after_path)
      { exit: status.exitstatus, output: stdout + stderr }
    end
  end

  it 'passes when the count held or grew and every sampled guest is unchanged',
     requirement: 'a-data-check-compares-the-table-before-and-after-cutover',
     scenario: 'unchanged-data-passes' do
    [100, 120].each do |count|
      after = before.merge('item_count' => count, 'sample' => { grace => 5, ada => 3, 'c' * 64 => 1 })
      result = compare(before, after)
      expect(result[:exit]).to eq(0), "item count #{count}: #{result[:output]}"
    end
  end

  it 'fails and prints both counts when the item count dropped',
     requirement: 'a-data-check-compares-the-table-before-and-after-cutover',
     scenario: 'a-dropped-item-count-fails' do
    result = compare(before, before.merge('item_count' => 99))

    expect(result[:exit]).to eq(1)
    expect(result[:output]).to match(/\b100\b/)
    expect(result[:output]).to match(/\b99\b/)
  end

  it 'prints one line per changed or missing guest',
     requirement: 'a-data-check-compares-the-table-before-and-after-cutover',
     scenario: 'a-changed-or-missing-guest-count-fails' do
    result = compare(before, before.merge('sample' => { ada => 4 }))
    lines = result[:output].lines

    expect(result[:exit]).to eq(1)
    changed = lines.select { |line| line.include?(ada) }
    missing = lines.select { |line| line.include?(grace) }
    expect(changed.size).to eq(1)
    expect(changed.first).to match(/\b3\b/)
    expect(changed.first).to match(/\b4\b/)
    expect(missing.size).to eq(1)
    expect(missing.first).to match(/\b5\b/)
    expect(missing.first).to match(/missing/i)
  end
end
