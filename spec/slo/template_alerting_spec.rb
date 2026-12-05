# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'yaml'

# Red tests for the add-slos change (capability: slo-alerting).
#
# Parses the real infra/template.yaml. CloudFormation short tags load as plain
# strings, so `!Ref AWS::StackName` reads as "AWS::StackName" and a `!Sub` string
# keeps its ${...} placeholders.
RSpec.describe 'SLO alerting in infra/template.yaml' do
  let(:template) { YAML.safe_load_file(File.expand_path('../../infra/template.yaml', __dir__), aliases: true) }
  let(:stack) { 'AWS::StackName' }
  let(:window_alarms) { %w[FastBurn1hAlarm FastBurn5mAlarm SlowBurn6hAlarm SlowBurn30mAlarm] }

  def properties(name)
    resource = template.dig('Resources', name)
    expect(resource).not_to be_nil, "the template has no resource #{name}"
    resource.fetch('Properties')
  end

  def query(name, query_id)
    found = properties(name).fetch('Metrics').find { |q| q['Id'] == query_id }
    expect(found).not_to be_nil, "#{name} has no metric query #{query_id}"
    found
  end

  def dimensions(name, query_id)
    query(name, query_id).dig('MetricStat', 'Metric', 'Dimensions').to_h { |d| [d['Name'], d['Value']] }
  end

  def expect_window(name, period, threshold)
    props = properties(name)
    expect(props).to include('Threshold' => threshold, 'ComparisonOperator' => 'GreaterThanThreshold',
                             'EvaluationPeriods' => 1, 'DatapointsToAlarm' => 1)
    expect(%w[errors total].map { |id| query(name, id).dig('MetricStat', 'Period') }).to eq([period, period])
  end

  def dashboard_body
    raw = properties('SloDashboard').fetch('DashboardBody')
    JSON.parse(raw.gsub(/\$\{[^}]+\}/, 'X'))
  end

  def raw_dashboard_body
    properties('SloDashboard').fetch('DashboardBody')
  end

  it 'has the 1h and 5m fast-burn alarms at 0.0144',
     requirement: 'burn-rate-alarms-measure-the-error-ratio-on-the-emf-metrics',
     scenario: 'fast-burn-alarms' do
    expect_window('FastBurn1hAlarm', 3600, 0.0144)
    expect_window('FastBurn5mAlarm', 300, 0.0144)
  end

  it 'has the 6h and 30m slow-burn alarms at 0.006',
     requirement: 'burn-rate-alarms-measure-the-error-ratio-on-the-emf-metrics',
     scenario: 'slow-burn-alarms' do
    expect_window('SlowBurn6hAlarm', 21_600, 0.006)
    expect_window('SlowBurn30mAlarm', 1800, 0.006)
  end

  it 'divides server errors by all requests, both for this stack and not synthetic',
     requirement: 'burn-rate-alarms-measure-the-error-ratio-on-the-emf-metrics',
     scenario: 'error-ratio-is-computed-from-the-two-dimension-sets' do
    base = { 'Service' => 'greeter-http', 'Stack' => stack, 'Synthetic' => 'false' }

    expect(dimensions('FastBurn1hAlarm', 'errors')).to eq(base.merge('Outcome' => 'server_error'))
    expect(dimensions('FastBurn1hAlarm', 'total')).to eq(base)
    expect(query('FastBurn1hAlarm', 'ratio')['Expression']).to match(%r{errors.*/\s*total})
    expect(query('FastBurn1hAlarm', 'errors').dig('MetricStat', 'Metric', 'Namespace')).to eq('greeterHQ/greeter-http')
  end

  it 'filters every query of every window alarm on the stack\'s own name',
     requirement: 'burn-rate-alarms-measure-the-error-ratio-on-the-emf-metrics',
     scenario: 'another-stack-s-requests-do-not-move-the-alarm' do
    window_alarms.each do |name|
      %w[errors total].each do |id|
        expect(dimensions(name, id)).to include('Stack' => stack), "#{name} #{id} has no Stack dimension"
      end
    end
  end

  it 'yields 0 for a window with no requests and treats missing data as not breaching',
     requirement: 'burn-rate-alarms-measure-the-error-ratio-on-the-emf-metrics',
     scenario: 'no-traffic-does-not-alarm' do
    window_alarms.each do |name|
      expect(query(name, 'ratio')['Expression']).to include('FILL(errors, 0)').and include('IF(total > 0')
      expect(properties(name)['TreatMissingData']).to eq('notBreaching')
    end
  end

  it 'pages through PagingTopic only when the 1h and 5m alarms are both in alarm',
     requirement: 'window-pairs-are-combined-with-and-into-composite-alarms',
     scenario: 'fast-burn-pages-only-when-both-windows-burn' do
    props = properties('FastBurnPageAlarm')

    expect(props['AlarmRule']).to eq('ALARM("${FastBurn1hAlarm}") AND ALARM("${FastBurn5mAlarm}")')
    expect(props['AlarmDescription']).to start_with('PAGE')
    expect(props).to include('AlarmActions' => ['PagingTopic'], 'OKActions' => ['PagingTopic'])
  end

  it 'raises a ticket through PagingTopic only when the 6h and 30m alarms are both in alarm',
     requirement: 'window-pairs-are-combined-with-and-into-composite-alarms',
     scenario: 'slow-burn-raises-a-ticket-only-when-both-windows-burn' do
    props = properties('SlowBurnTicketAlarm')

    expect(props['AlarmRule']).to eq('ALARM("${SlowBurn6hAlarm}") AND ALARM("${SlowBurn30mAlarm}")')
    expect(props['AlarmDescription']).to start_with('TICKET')
    expect(props).to include('AlarmActions' => ['PagingTopic'], 'OKActions' => ['PagingTopic'])
  end

  it 'gives the four window alarms no actions',
     requirement: 'window-pairs-are-combined-with-and-into-composite-alarms',
     scenario: 'window-alarms-do-not-notify' do
    window_alarms.each do |name|
      expect(properties(name).keys & %w[AlarmActions OKActions InsufficientDataActions]).to be_empty
    end
  end

  it 'keeps HttpLatencyP95Alarm on API Gateway p95 with the literal threshold 300, the value in docs/slos.yaml',
     requirement: 'the-latency-slo-keeps-httplatencyp95alarm',
     scenario: 'threshold-equals-the-objective' do
    props = properties('HttpLatencyP95Alarm')
    slos = YAML.safe_load_file(File.expand_path('../../docs/slos.yaml', __dir__)).fetch('slos')
    expected = slos.find { |slo| slo['name'] == 'latency_p95' }.dig('alarm', 'threshold_ms')

    expect(props).to include('Namespace' => 'AWS/ApiGateway', 'MetricName' => 'Latency', 'ExtendedStatistic' => 'p95')
    expect(props['Threshold']).to eq(300)
    expect(props['Threshold']).to eq(expected)
  end

  it 'defines no Latencyp95ThresholdMs parameter, so a deploy cannot keep an older threshold',
     requirement: 'the-latency-slo-keeps-httplatencyp95alarm',
     scenario: 'the-template-has-no-latency-threshold-parameter' do
    expect(template.fetch('Parameters', {})).not_to have_key('Latencyp95ThresholdMs')
  end

  it 'lists PagingTopic as the alarm action and the OK action of HttpLatencyP95Alarm',
     requirement: 'the-latency-slo-keeps-httplatencyp95alarm',
     scenario: 'the-latency-alarm-still-notifies-pagingtopic' do
    props = properties('HttpLatencyP95Alarm')

    expect(props['AlarmActions']).to eq(['PagingTopic'])
    expect(props['OKActions']).to eq(['PagingTopic'])
  end

  it 'has the four widgets',
     requirement: 'a-dashboard-shows-the-sli-the-error-budget-and-the-burn-rate',
     scenario: 'dashboard-has-the-widgets' do
    titles = dashboard_body.fetch('widgets').map { |w| w.dig('properties', 'title') }

    expect(titles).to eq(['Availability SLI (28d)', 'Error budget remaining (28d)', 'Burn rate', 'Latency p95'])
  end

  it 'names the dashboard after the stack',
     requirement: 'a-dashboard-shows-the-sli-the-error-budget-and-the-burn-rate',
     scenario: 'dashboard-is-named-after-the-stack' do
    expect(properties('SloDashboard')['DashboardName']).to eq('${AWS::StackName}-slo')
  end

  it 'uses the alarms\' namespace, stack filter and the error budget 0.001',
     requirement: 'a-dashboard-shows-the-sli-the-error-budget-and-the-burn-rate',
     scenario: 'dashboard-uses-the-slo-s-budget-metrics-and-stack' do
    body = raw_dashboard_body

    expect(body).to include('"greeterHQ/greeter-http"', '"Service","greeter-http"', '"Stack","${AWS::StackName}"')
    expect(body).to include('"Synthetic","false"').and include('"Outcome","server_error"')
    expect(body).to include('0.001')
  end
end
