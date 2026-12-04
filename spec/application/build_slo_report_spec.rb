# frozen_string_literal: true

require 'spec_helper'
require 'aws-sdk-cloudwatch'
require 'yaml'

# Red tests for the add-slos change (capability: slo-report).
#
# Drives Application::BuildSloReport with a fake MetricsReader that records every
# query and answers from a table. Interface these examples commit it to (the
# design leaves the names open): BuildSloReport.new(slos:, stack:, api_id:,
# metrics_reader:, clock:) and #call returning the report Hash; the reader port
# Ports::MetricsReader with #sum(namespace:, metric:, dimensions:, from:, to:,
# period:) returning a number (0 for no data) and #percentile(namespace:,
# metric:, dimensions:, percentile:, from:, to:) returning a Float or nil.
RSpec.describe 'GreeterHttp::Application::BuildSloReport' do
  let(:slos) { YAML.safe_load_file(File.expand_path('../fixtures/slo/slos.yaml', __dir__)).fetch('slos') }
  let(:clock) { Greeter::Core::Testing::FixedClock.new(Time.utc(2026, 12, 7, 6, 23, 0)) }
  let(:window_28d) { 28 * 24 * 3600 }

  # Answers sum queries from counts keyed by [:bad or :total, window seconds].
  let(:fake_class) do
    Class.new do
      attr_reader :queries

      def initialize(counts:, p95: 212.5)
        @counts = counts
        @p95 = p95
        @queries = []
      end

      def sum(namespace:, metric:, dimensions:, from:, to:, period:) # rubocop:disable Metrics/ParameterLists
        @queries << { namespace: namespace, metric: metric, dimensions: dimensions }
        @counts.fetch([dimensions.key?('Outcome') ? :bad : :total, (to - from).round], 0)
      end

      def percentile(namespace:, metric:, dimensions:, percentile:, from:, to:) # rubocop:disable Metrics/ParameterLists
        @queries << { namespace: namespace, metric: metric, dimensions: dimensions, percentile: percentile }
        @p95
      end
    end
  end

  let(:counts) do
    { [:total, window_28d] => 1_000_000, [:bad, window_28d] => 500,
      [:total, 21_600] => 1_000, [:bad, 21_600] => 6,
      [:total, 3_600] => 1_000, [:bad, 3_600] => 6 }
  end
  let(:reader) { fake_class.new(counts: counts) }

  def build(reader:, stack: 'greeter-http-prod', api_id: 'abc123')
    GreeterHttp::Application::BuildSloReport.new(
      slos: slos, stack: stack, api_id: api_id, metrics_reader: reader, clock: clock
    ).call
  end

  def entry(report, name)
    report.fetch('slos').find { |e| e['name'] == name }
  end

  it 'returns the schema and one entry per SLO with exactly the agreed keys',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'report-has-the-agreed-shape' do
    report = build(reader: reader)
    keys = %w[name objective window_days sli budget_remaining burn_rate_1h burn_rate_6h]

    expect(report['schema']).to eq('greeterhq.slo-report.v1')
    expect(report['slos'].map { |e| e['name'] }).to eq(%w[availability latency_p95])
    expect(report['slos'].map { |e| e.keys.sort }).to all(eq(keys.sort))
  end

  it 'computes sli, budget remaining and the burn rates from the counts',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'availability-figures-are-computed-from-the-counts' do
    availability = entry(build(reader: reader), 'availability')

    expect(availability).to include('objective' => 0.999, 'window_days' => 28)
    expect(availability['sli']).to be_within(1e-9).of(0.9995)
    expect(availability['budget_remaining']).to be_within(1e-9).of(0.5)
    expect(availability['burn_rate_1h']).to be_within(1e-9).of(6.0)
    expect(availability['burn_rate_6h']).to be_within(1e-9).of(6.0)
  end

  it 'asks only for non-synthetic requests of the named stack',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'only-non-synthetic-requests-of-one-stack-are-counted' do
    build(reader: reader, stack: 'greeter-http-prod')
    availability_queries = reader.queries.select { |q| q[:namespace] == 'greeterHQ/greeter-http' }
    base = { 'Service' => 'greeter-http', 'Stack' => 'greeter-http-prod', 'Synthetic' => 'false' }

    expect(availability_queries).not_to be_empty
    expect(availability_queries.map { |q| q[:dimensions].except('Outcome') }.uniq).to eq([base])
    expect(availability_queries.map { |q| q[:dimensions]['Outcome'] }.uniq).to contain_exactly(nil, 'server_error')
    expect(availability_queries.map { |q| q[:dimensions]['Synthetic'] }).to all(eq('false'))
  end

  it 'reports no sli, budget or burn rate for a window with no requests',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'a-window-with-no-requests-has-no-figures' do
    availability = entry(build(reader: fake_class.new(counts: {})), 'availability')

    expect(availability.values_at('sli', 'budget_remaining', 'burn_rate_1h',
'burn_rate_6h')).to eq([nil, nil, nil, nil])
  end

  it 'reports the p95 for the named API and no budget or burn rate',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'the-latency-entry-reports-the-percentile' do
    latency = entry(build(reader: reader, api_id: 'abc123'), 'latency_p95')
    query = reader.queries.find { |q| q[:percentile] }

    expect(query).to include(namespace: 'AWS/ApiGateway', metric: 'Latency', dimensions: { 'ApiId' => 'abc123' },
                             percentile: 95)
    expect(latency).to include('objective' => 300, 'sli' => 212.5, 'budget_remaining' => nil,
                               'burn_rate_1h' => nil, 'burn_rate_6h' => nil)
  end

  it 'builds no AWS client while building the report',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'no-aws-client-is-built-inside-the-report-logic' do
    allow(Aws::CloudWatch::Client).to receive(:new).and_call_original

    build(reader: reader)

    expect(Aws::CloudWatch::Client).not_to have_received(:new)
  end
end
