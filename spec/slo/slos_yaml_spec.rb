# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the add-slos change (capability: slo-definitions).
#
# docs/slos.yaml is the single source of truth for the SLOs. These examples read
# the committed file, so they stay red until it is written.
RSpec.describe 'docs/slos.yaml' do
  let(:path) { File.expand_path('../../docs/slos.yaml', __dir__) }

  def file
    expect(File).to exist(path), 'docs/slos.yaml does not exist yet'
    YAML.safe_load_file(path)
  end

  def slo(name)
    found = file.fetch('slos').find { |entry| entry['name'] == name }
    expect(found).not_to be_nil, "docs/slos.yaml has no SLO named #{name}"
    found
  end

  def availability_sets
    sli = slo('availability').fetch('sli')
    [sli.dig('total', 'dimensions'), sli.dig('bad', 'dimensions')]
  end

  it 'defines the availability SLO',
     requirement: 'docs-slos-yaml-is-the-single-source-of-truth-for-the-slos',
     scenario: 'availability-slo-is-defined' do
    availability = slo('availability')
    total = { 'Service' => 'greeter-http', 'Stack' => '$STACK', 'Synthetic' => 'false' }

    expect(availability).to include('objective' => 0.999, 'window_days' => 28)
    expect(availability.dig('sli', 'namespace')).to eq('greeterHQ/greeter-http')
    expect(availability.dig('sli', 'metric')).to eq('Requests')
    expect(availability.dig('sli', 'total', 'dimensions')).to eq(total)
    expect(availability.dig('sli', 'bad', 'dimensions')).to eq(total.merge('Outcome' => 'server_error'))
  end

  it 'defines the latency SLO over all requests at API Gateway',
     requirement: 'docs-slos-yaml-is-the-single-source-of-truth-for-the-slos',
     scenario: 'latency-slo-is-defined' do
    latency = slo('latency_p95')

    expect(latency).to include('objective' => 300, 'percentile' => 95, 'window_days' => 28)
    expect(latency.dig('sli', 'namespace')).to eq('AWS/ApiGateway')
    expect(latency.dig('sli', 'metric')).to eq('Latency')
    expect(latency['description']).to match(/synthetic/i)
  end

  it 'defines the fast and slow burn alarms and stores no error-ratio threshold',
     requirement: 'docs-slos-yaml-is-the-single-source-of-truth-for-the-slos',
     scenario: 'burn-rate-alarms-are-defined' do
    alarms = slo('availability').fetch('alarms')

    expect(alarms).to eq(
      [{ 'name' => 'fast-burn', 'severity' => 'page', 'burn_rate' => 14.4,
         'long_window_minutes' => 60, 'short_window_minutes' => 5 },
       { 'name' => 'slow-burn', 'severity' => 'ticket', 'burn_rate' => 6,
         'long_window_minutes' => 360, 'short_window_minutes' => 30 }]
    )
    expect(alarms.flat_map(&:keys).grep(/threshold|ratio/i)).to be_empty
  end

  it 'counts only Outcome=server_error as bad, so a 4xx is a good event',
     requirement: 'the-availability-sli-excludes-synthetic-traffic-and-counts-4xx-as-available',
     scenario: 'a-4xx-response-is-a-good-event' do
    total, bad = availability_sets

    expect(bad['Outcome']).to eq('server_error')
    expect(total).not_to have_key('Outcome')
  end

  it 'puts a 5xx response in the bad count and in the total',
     requirement: 'the-availability-sli-excludes-synthetic-traffic-and-counts-4xx-as-available',
     scenario: 'a-5xx-response-is-a-bad-event' do
    total, bad = availability_sets

    expect(bad).to eq(total.merge('Outcome' => 'server_error'))
  end

  it 'selects Synthetic=false in every dimension set',
     requirement: 'the-availability-sli-excludes-synthetic-traffic-and-counts-4xx-as-available',
     scenario: 'synthetic-requests-are-not-in-the-sli' do
    expect(availability_sets.map { |set| set['Synthetic'] }).to eq(%w[false false])
  end

  it 'has a Stack dimension in every dimension set',
     requirement: 'the-availability-sli-excludes-synthetic-traffic-and-counts-4xx-as-available',
     scenario: 'another-stack-s-requests-are-not-in-the-sli' do
    expect(availability_sets.map { |set| set['Stack'] }).to eq(%w[$STACK $STACK])
  end

  it 'declares its schema and names every SLO',
     requirement: 'k6-reads-an-export-of-docs-slos-yaml-and-greeter-docs-reads-the-file',
     scenario: 'the-file-declares-its-schema' do
    expect(file['schema']).to eq('greeterhq.slos.v1')
    expect(file.fetch('slos').map { |entry| entry['name'] }).to eq(%w[availability latency_p95])
  end
end
