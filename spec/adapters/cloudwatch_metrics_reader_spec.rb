# frozen_string_literal: true

require 'spec_helper'
require 'aws-sdk-cloudwatch'

# Red tests for the add-slos change (capability: slo-report).
#
# The adapter gets a stubbed Aws::CloudWatch::Client (no network, no credentials)
# and must read GetMetricData pages, sum the values, and map every service error.
RSpec.describe 'GreeterHttp::Adapters::CloudWatchMetricsReader' do
  let(:client) { Aws::CloudWatch::Client.new(stub_responses: true, region: 'eu-west-2') }
  let(:reader) { GreeterHttp::Adapters::CloudWatchMetricsReader.new(client: client) }
  let(:to) { Time.utc(2026, 12, 7, 6, 23, 0) }
  let(:dimensions) { { 'Service' => 'greeter-http', 'Stack' => 'greeter-http-prod', 'Synthetic' => 'false' } }

  def sum(from: to - 3600, period: 60)
    reader.sum(namespace: 'greeterHQ/greeter-http', metric: 'Requests', dimensions: dimensions,
               from: from, to: to, period: period)
  end

  it 'sums the values of every page of GetMetricData' do
    first_page = { metric_data_results: [{ id: 'm', status_code: 'PartialData', values: [10.0, 5.0] }],
                   next_token: 'page2' }
    last_page = { metric_data_results: [{ id: 'm', status_code: 'Complete', values: [7.0] }] }
    client.stub_responses(:get_metric_data, first_page, last_page)

    expect(sum).to eq(22.0)
    expect(client.api_requests.size).to eq(2)
  end

  it 'asks for the Sum statistic of the metric with its dimensions, period and range' do
    client.stub_responses(:get_metric_data, metric_data_results: [{ id: 'm', values: [1.0] }])

    sum(from: to - 21_600, period: 300)
    params = client.api_requests.first[:params]
    stat = params[:metric_data_queries].first[:metric_stat]

    expect(stat[:metric]).to include(namespace: 'greeterHQ/greeter-http', metric_name: 'Requests')
    expect(stat[:metric][:dimensions]).to match_array(dimensions.map { |k, v| { name: k, value: v } })
    expect(stat).to include(period: 300, stat: 'Sum')
    expect([params[:start_time], params[:end_time]]).to eq([to - 21_600, to])
  end

  it 'returns 0 when there are no datapoints' do
    client.stub_responses(:get_metric_data, metric_data_results: [{ id: 'm', values: [] }])

    expect(sum).to eq(0)
  end

  it 'asks for the p95 statistic and returns the value, or nil without datapoints' do
    client.stub_responses(:get_metric_data, metric_data_results: [{ id: 'm', values: [212.5] }])
    value = reader.percentile(namespace: 'AWS/ApiGateway', metric: 'Latency', dimensions: { 'ApiId' => 'abc123' },
                              percentile: 95, from: to - 2_419_200, to: to)

    expect(value).to eq(212.5)
    expect(client.api_requests.first[:params][:metric_data_queries].first[:metric_stat][:stat]).to eq('p95')

    client.stub_responses(:get_metric_data, metric_data_results: [{ id: 'm', values: [] }])
    expect(reader.percentile(namespace: 'AWS/ApiGateway', metric: 'Latency', dimensions: { 'ApiId' => 'nope' },
                             percentile: 95, from: to - 3600, to: to)).to be_nil
  end

  it 'maps an Aws::CloudWatch service error to MetricsUnavailable, with no Aws text in the message',
     requirement: 'a-cloudwatch-failure-produces-no-report',
     scenario: 'the-cloudwatch-adapter-maps-sdk-errors' do
    client.stub_responses(:get_metric_data, 'InternalServiceError')

    expect { sum }.to raise_error(GreeterHttp::Ports::MetricsReader::MetricsUnavailable) { |e|
      expect(e.message).not_to include('Aws::')
    }
  end
end
