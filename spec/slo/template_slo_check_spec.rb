# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/slo_check'

# Red tests for the add-slos change (capability: slo-definitions).
#
# SloCheck compares a template with an SLO file. The fixtures in
# spec/fixtures/slo/ are templates with one value changed, so "rspec fails on a
# disagreement" is itself tested. The last example runs the check on the real
# docs/slos.yaml and infra/template.yaml.
RSpec.describe 'SloCheck' do
  let(:fixtures) { File.expand_path('../fixtures/slo', __dir__) }
  let(:slos_fixture) { File.join(fixtures, 'slos.yaml') }

  def check(template, slos: slos_fixture)
    SloCheck.call(slos_path: slos, template_path: File.join(fixtures, template))
  end

  it 'finds no disagreement in a matching template',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'matching-template-passes' do
    expect(check('template-ok.yaml')).to eq([])
  end

  it 'names the alarm, the template value and the expected value for a wrong burn-rate threshold',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'a-disagreeing-burn-rate-threshold-fails-rspec' do
    expect(check('template-wrong-burn.yaml')).to include('FastBurn1hAlarm threshold is 0.0288, expected 0.0144')
  end

  it 'names the alarm, 1000 and 300 for a wrong latency threshold',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'a-disagreeing-latency-threshold-fails-rspec' do
    expect(check('template-wrong-latency.yaml')).to include('HttpLatencyP95Alarm threshold is 1000, expected 300')
  end

  it 'names the alarm for a wrong period and for an alarm the template lacks',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'a-disagreeing-window-fails-rspec' do
    expect(check('template-wrong-period.yaml'))
      .to include(a_string_matching(/SlowBurn6hAlarm .* period is 3600, expected 21600/))
    expect(check('template-missing-alarm.yaml')).to include('SlowBurn30mAlarm is not in the template')
  end

  it 'names the alarm for a query with no Stack dimension',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'a-query-without-the-stack-dimension-fails-rspec' do
    problems = check('template-no-stack.yaml')

    expect(problems).to include(a_string_matching(/FastBurn5mAlarm errors dimensions .*Stack/))
  end

  it 'compares the alarm\'s literal Threshold with threshold_ms, not with the objective',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'the-latency-threshold-is-compared-with-threshold-ms' do
    differs = File.join(fixtures, 'slos-threshold-ms.yaml')

    expect(check('template-ok.yaml', slos: differs)).to include('HttpLatencyP95Alarm threshold is 300, expected 250')
    expect(check('template-latency-ref.yaml'))
      .to include(a_string_matching(/HttpLatencyP95Alarm threshold is a reference .*LatencyTarget.*not a number/))
  end

  it 'fails and names the parameter when Latencyp95ThresholdMs is defined again, even with a literal Threshold',
     requirement: 'the-template-s-alarm-thresholds-match-docs-slos-yaml',
     scenario: 'a-reappearing-latency-threshold-parameter-fails-rspec' do
    expect(check('template-latency-parameter.yaml')).to include(a_string_starting_with('Latencyp95ThresholdMs'))
  end

  it 'finds no disagreement between the real docs/slos.yaml and infra/template.yaml' do
    root = File.expand_path('../..', __dir__)
    slos = File.join(root, 'docs', 'slos.yaml')
    expect(File).to exist(slos), 'docs/slos.yaml does not exist yet'

    expect(SloCheck.call(slos_path: slos, template_path: File.join(root, 'infra', 'template.yaml'))).to eq([])
  end
end
