# frozen_string_literal: true

require 'spec_helper'
require 'aws-sdk-cloudwatch'
require 'fileutils'
require 'json'
require 'stringio'

# Red tests for the add-slos change (capability: slo-report).
#
# bin/slo-report is loaded in this process with Aws.config[:cloudwatch] holding
# stubbed responses, so it makes no network call and needs no credentials. It
# reads SLO_STACK_NAME and SLO_API_ID and writes tmp/slo-report.json.
RSpec.describe 'bin/slo-report' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(root, 'bin', 'slo-report') }
  let(:report_path) { File.join(root, 'tmp', 'slo-report.json') }
  let(:good_env) { { 'SLO_STACK_NAME' => 'greeter-http-prod', 'SLO_API_ID' => 'dhsuw1brrc' } }

  # Answers every GetMetricData query: 1,000 requests and 6 server errors for the
  # availability queries, and the given values for the API Gateway latency query.
  def responder(latency_values:)
    lambda do |context|
      results = context.params[:metric_data_queries].map do |query|
        dims = query[:metric_stat][:metric][:dimensions].to_h { |d| [d[:name], d[:value]] }
        values = if dims.key?('ApiId') then latency_values
                 elsif dims.key?('Outcome') then [6.0]
                 else [1000.0]
                 end
        { id: query[:id], status_code: 'Complete', values: values }
      end
      { metric_data_results: results }
    end
  end

  def run_script(env:, stub:) # rubocop:disable Metrics/AbcSize
    expect(File).to exist(script), 'bin/slo-report does not exist yet'
    FileUtils.rm_f(report_path)
    saved_env = ENV.to_h
    saved_config = Aws.config[:cloudwatch]
    saved_io = [$stdout, $stderr]
    out = StringIO.new
    err = StringIO.new
    status = 0
    begin
      %w[SLO_STACK_NAME SLO_API_ID].each { |name| ENV.delete(name) }
      env.each { |name, value| ENV[name] = value }
      Aws.config[:cloudwatch] = { region: 'eu-west-2', stub_responses: { get_metric_data: stub } }
      $stdout = out
      $stderr = err
      begin
        load script
      rescue SystemExit => e
        status = e.status
      end
    ensure
      $stdout, $stderr = saved_io
      Aws.config[:cloudwatch] = saved_config
      ENV.replace(saved_env)
    end
    [status, out.string, err.string]
  end

  after { FileUtils.rm_f(report_path) }

  it 'writes the report with the figures computed from the stubbed counts' do
    status, _out, err = run_script(env: good_env, stub: responder(latency_values: [212.5]))
    expect(status).to eq(0), err
    expect(File).to exist(report_path)

    report = JSON.parse(File.read(report_path))
    availability = report['slos'].find { |slo| slo['name'] == 'availability' }
    latency = report['slos'].find { |slo| slo['name'] == 'latency_p95' }

    expect(report['schema']).to eq('greeterhq.slo-report.v1')
    expect(availability['sli']).to be_within(1e-9).of(0.994)
    expect(availability['budget_remaining']).to be_within(1e-9).of(-5.0)
    expect(availability['burn_rate_1h']).to be_within(1e-9).of(6.0)
    expect(latency).to include('sli' => 212.5, 'budget_remaining' => nil)
  end

  it 'fails and names SLO_STACK_NAME when it is unset, writing no report',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'a-missing-stack-name-fails' do
    status, _out, err = run_script(env: { 'SLO_API_ID' => 'dhsuw1brrc' }, stub: responder(latency_values: [1.0]))

    expect(status).not_to eq(0)
    expect(err).to include('SLO_STACK_NAME')
    expect(File).not_to exist(report_path)
  end

  it 'fails and names SLO_API_ID when it is unset, writing no report',
     requirement: 'bin-slo-report-writes-the-slo-report',
     scenario: 'a-missing-api-id-fails' do
    status, _out, err = run_script(env: { 'SLO_STACK_NAME' => 'greeter-http-prod' },
                                   stub: responder(latency_values: [1.0]))

    expect(status).not_to eq(0)
    expect(err).to include('SLO_API_ID')
    expect(File).not_to exist(report_path)
  end

  it 'exits non-zero with no Aws:: text and no report when CloudWatch fails',
     requirement: 'a-cloudwatch-failure-produces-no-report',
     scenario: 'cloudwatch-is-unavailable' do
    status, out, err = run_script(env: good_env, stub: 'InternalServiceError')

    expect(status).not_to eq(0)
    expect(out + err).not_to include('Aws::')
    expect(err).not_to be_empty
    expect(File).not_to exist(report_path)
  end

  it 'exits 1 naming SLO_API_ID and writes no report when the latency query has no datapoints',
     requirement: 'a-latency-query-with-no-data-is-an-error',
     scenario: 'the-latency-query-returns-no-datapoints' do
    status, _out, err = run_script(env: good_env.merge('SLO_API_ID' => 'nosuchid'),
                                   stub: responder(latency_values: []))

    expect(status).to eq(1)
    expect(err).to include('SLO_API_ID')
    expect(File).not_to exist(report_path)
  end
end
