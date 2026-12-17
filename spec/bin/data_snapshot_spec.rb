# frozen_string_literal: true

require 'spec_helper'
require 'aws-sdk-dynamodb'
require 'digest'
require 'json'
require 'tmpdir'

# Red tests for the adopt-terraform change (capability: terraform-cutover).
#
# bin/data-snapshot TABLE OUT_JSON (design.md D8). Loading the script defines
# DataSnapshot without running it; DataSnapshot.run(table, out_path, client:)
# takes the DynamoDB client, so these examples pass a stubbed client
# (stub_responses: true) and nothing reaches AWS.
#
# The stub answers every Scan with the items given, whatever the filter, so the
# script must drop synthetic and dedupe items itself even if it also filters in
# the request.
RSpec.describe 'bin/data-snapshot' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'data-snapshot') }
  let(:table) { 'greeter-http-stage-GreetingsTable-EXAMPLE' }

  def load_script
    expect(File.exist?(script)).to be(true), 'bin/data-snapshot is missing'
    load script
  end

  def stub_client(count_pages: [{ count: 0 }], items: [])
    client = Aws::DynamoDB::Client.new(stub_responses: true, region: 'eu-west-2')
    requests = []
    count_index = 0
    client.stub_responses(:scan, lambda do |context|
      requests << context.params
      if context.params[:select] == 'COUNT'
        page = count_pages.fetch(count_index)
        count_index += 1
        { count: page[:count], scanned_count: page[:count], last_evaluated_key: page[:last_key] }
      else
        { items: items, count: items.size, scanned_count: items.size }
      end
    end)
    [client, requests]
  end

  def snapshot(client)
    Dir.mktmpdir do |dir|
      out = File.join(dir, 'snapshot.json')
      DataSnapshot.run(table, out, client: client)
      return [JSON.parse(File.read(out)), File.read(out)]
    end
  end

  it 'sums Select COUNT over every Scan page',
     requirement: 'a-data-check-compares-the-table-before-and-after-cutover',
     scenario: 'the-item-count-covers-every-page' do
    load_script
    first = { 'PK' => 'GUEST#Ada', 'SK' => 'COUNTER' }
    second = { 'PK' => 'GUEST#Grace', 'SK' => 'IKEY#key-2' }
    client, requests = stub_client(count_pages: [{ count: 5, last_key: first }, { count: 7, last_key: second },
                                                 { count: 9 }])

    data, = snapshot(client)
    counts = requests.select { |params| params[:select] == 'COUNT' }

    expect(counts.size).to eq(3)
    expect(counts.map { |params| params[:table_name] }).to all(eq(table))
    expect(counts[0]).not_to have_key(:exclusive_start_key)
    # The SDK marshals the key before the stub sees it ({ 'PK' => { s: 'GUEST#Ada' } }).
    plain = ->(key) { key.transform_values { |value| value.is_a?(Hash) ? value[:s] : value } }
    expect(plain.call(counts[1][:exclusive_start_key])).to eq(first)
    expect(plain.call(counts[2][:exclusive_start_key])).to eq(second)
    expect(data['item_count']).to eq(21)
  end

  it 'samples the same 20 real counter items, stored only as key hashes',
     requirement: 'a-data-check-compares-the-table-before-and-after-cutover',
     scenario: 'only-real-counter-items-are-sampled' do
    load_script
    real = (1..30).map { |i| { 'PK' => "GUEST#Guest Number #{i}", 'SK' => 'COUNTER', 'count' => i } }
    synthetic = (1..5).map do |i|
      { 'PK' => "synthetic#GUEST#Guest Number #{i}", 'SK' => 'COUNTER', 'count' => 100 + i }
    end
    dedupe = (1..10).map do |i|
      { 'PK' => "GUEST#Guest Number #{i}", 'SK' => "IKEY#key-#{i}", 'expires_at' => 1_900_000_000 }
    end
    expected = real.to_h { |item| [Digest::SHA256.hexdigest(item['PK']), item['count']] }
                   .sort.first(20).to_h

    first, first_text = snapshot(stub_client(items: real + synthetic + dedupe).first)
    second, = snapshot(stub_client(items: (dedupe + synthetic + real).shuffle(random: Random.new(7))).first)

    expect(first['sample'].transform_values(&:to_i)).to eq(expected)
    expect(second['sample']).to eq(first['sample'])
    expect(first['sample'].keys).to all(match(/\A\h{64}\z/))
    expect(first_text).not_to include('Guest Number')
    expect(first_text).not_to include('synthetic#')
  end
end
