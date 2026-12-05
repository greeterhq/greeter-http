# frozen_string_literal: true

require 'yaml'

# Compares an SAM/CloudFormation template with docs/slos.yaml and returns a list
# of disagreements (empty when they agree). Test support for the add-slos change:
# the template holds literal numbers, and this check keeps them in line with the
# SLO file. CloudFormation short tags load as plain strings, so `!Ref
# AWS::StackName` reads as "AWS::StackName".
module SloCheck
  STACK_REF = 'AWS::StackName'
  LATENCY_ALARM = 'HttpLatencyP95Alarm'
  LATENCY_PARAMETER = 'Latencyp95ThresholdMs'

  module_function

  # @param slos_path [String] path of an SLO file (docs/slos.yaml or a fixture)
  # @param template_path [String] path of a template
  # @return [Array<String>] one message per disagreement, naming the alarm
  def call(slos_path:, template_path:)
    slos = YAML.safe_load_file(slos_path).fetch('slos')
    template = YAML.safe_load_file(template_path, aliases: true)
    problems = []
    availability = slos.find { |slo| slo['name'] == 'availability' }
    latency = slos.find { |slo| slo['name'] == 'latency_p95' }
    problems.concat(availability_problems(availability, template))
    problems.concat(latency_problems(latency, template))
    problems.concat(dashboard_problems(availability, template))
    problems
  end

  def availability_problems(slo, template)
    budget = 1 - slo['objective']
    slo['alarms'].flat_map do |alarm|
      [alarm['long_window_minutes'], alarm['short_window_minutes']].flat_map do |minutes|
        name = alarm_name(alarm['name'], minutes)
        burn_alarm_problems(name, template, slo, alarm['burn_rate'] * budget, minutes * 60)
      end
    end
  end

  def burn_alarm_problems(name, template, slo, threshold, period)
    properties = template.dig('Resources', name, 'Properties')
    return ["#{name} is not in the template"] if properties.nil?

    problems = []
    unless (properties['Threshold'].to_f - threshold).abs < 1e-9
      problems << "#{name} threshold is #{properties['Threshold']}, expected #{threshold.round(9)}"
    end
    queries = properties.fetch('Metrics', []).select { |query| query['MetricStat'] }
    queries.each { |query| problems.concat(query_problems(name, query, slo, period)) }
    problems << "#{name} has no errors and total queries" if queries.size != 2
    problems
  end

  def query_problems(name, query, slo, period) # rubocop:disable Metrics/AbcSize
    stat = query['MetricStat']
    metric = stat['Metric']
    kind = query['Id']
    expected = slo.dig('sli', kind == 'errors' ? 'bad' : 'total', 'dimensions').transform_values do |value|
      value == '$STACK' ? STACK_REF : value
    end
    actual = Array(metric['Dimensions']).to_h { |dim| [dim['Name'], dim['Value']] }
    problems = []
    problems << "#{name} #{kind} period is #{stat['Period']}, expected #{period}" unless stat['Period'] == period
    unless metric['Namespace'] == slo.dig('sli', 'namespace') && metric['MetricName'] == slo.dig('sli', 'metric')
      problems << "#{name} #{kind} reads #{metric['Namespace']} #{metric['MetricName']}, expected the SLO's metric"
    end
    unless actual == expected
      problems << "#{name} #{kind} dimensions are #{actual}, expected #{expected} (Stack must be the stack's own name)"
    end
    problems
  end

  # The alarm's Threshold must be the literal number threshold_ms of the SLO's
  # alarm, and the template must not define the parameter again: a deploy to an
  # existing stack keeps a parameter's previous value, so the old threshold stays.
  def latency_problems(slo, template)
    problems = []
    if template.dig('Parameters', LATENCY_PARAMETER)
      problems << "#{LATENCY_PARAMETER} is a parameter of the template; a deploy to an existing stack keeps its " \
                  'previous value, so the threshold must be a literal on the alarm'
    end
    threshold = template.dig('Resources', LATENCY_ALARM, 'Properties', 'Threshold')
    return problems << "#{LATENCY_ALARM} is not in the template" if threshold.nil?

    expected = slo.dig('alarm', 'threshold_ms')
    if !threshold.is_a?(Numeric)
      problems << "#{LATENCY_ALARM} threshold is a reference (#{threshold}), not a number; expected #{expected}"
    elsif threshold != expected
      problems << "#{LATENCY_ALARM} threshold is #{threshold}, expected #{expected}"
    end
    problems
  end

  def dashboard_problems(slo, template)
    body = template.dig('Resources', 'SloDashboard', 'Properties', 'DashboardBody').to_s
    budget = (1 - slo['objective']).round(9).to_s
    return [] if body.include?(budget)

    ["SloDashboard does not use the error budget #{budget}"]
  end

  # fast-burn + 60 minutes -> FastBurn1hAlarm; slow-burn + 30 -> SlowBurn30mAlarm.
  def alarm_name(alarm, minutes)
    label = minutes >= 60 ? "#{minutes / 60}h" : "#{minutes}m"
    "#{alarm.split('-').map(&:capitalize).join}#{label}Alarm"
  end
end
