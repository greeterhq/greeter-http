# frozen_string_literal: true

require 'yaml'

# The checks the cost-on-pull-request specs run on workflow and config text.
# Each takes text or parsed YAML, so a spec can run it on the repository's file
# (a positive control) and on inline fixtures that it must reject, which keeps a
# check from passing only because it never looks.
module CostChecks
  TOKEN_NAME = /INFRACOST_CLI_AUTHENTICATION_TOKEN/i
  ACTION_SHA = '57439dfedd082925ec2ea437469312b772518f17'
  DIFF_USES = "infracost/actions/diff@#{ACTION_SHA}".freeze
  DIGEST = 'sha256:ee7fa104b8e611ee7950bff2b933b41f9a142f75e1cb72d5f521cc96be3de967'
  DIFF_WITH_KEYS = %w[api-key base-path head-path version].freeze
  PROJECT_KEYS = %w[name path terraform type].freeze
  PROJECTS = [%w[greeter-http-stage stage.tfvars], %w[greeter-http-prod prod.tfvars]].freeze

  # The forbidden forms found in one workflow's text (r3).
  def forbidden_forms(text)
    data = YAML.safe_load(text, aliases: false) || {}
    found = []
    found << 'pull_request_target' if trigger_names(data).include?('pull_request_target')
    found << 'secrets: inherit' if data.fetch('jobs', {}).values.any? { |job| job['secrets'] == 'inherit' }
    found << 'toJSON(secrets)' if text.match?(/toJSON\s*\(\s*secrets\s*\)/i)
    found << 'secrets[' if text.match?(/secrets\s*\[/i)
    found
  end

  def trigger_names(data)
    on = data['on'] || data[true]
    case on
    when Hash then on.keys.map(&:to_s)
    when Array then on.map(&:to_s)
    else [on.to_s]
    end
  end

  # [location] of every mention of the token name in the parsed YAML: keys and
  # string values, in any letter case, so the bracket form counts too (r2).
  def token_mentions(data, path = [])
    case data
    when Hash
      data.flat_map do |key, value|
        Array.new(key.to_s.scan(TOKEN_NAME).size) { path + [key.to_s] } + token_mentions(value, path + [key.to_s])
      end
    when Array then data.each_with_index.flat_map { |item, index| token_mentions(item, path + [index]) }
    when String then Array.new(data.scan(TOKEN_NAME).size) { path }
    else []
    end
  end

  # "step:<name>/env/HAS_TOKEN" for a path into a step, else the path.
  def mention_location(root, path)
    return path.join('/') unless path[2] == 'steps'

    "step:#{root.dig(*path[0..3])['name']}/#{path[4..].join('/')}"
  end

  # The pin problems of a workflow's diff step; each names what was expected (r5).
  def pin_problems(text)
    data = YAML.safe_load(text, aliases: false)
    steps = data.fetch('jobs', {}).values.flat_map { |job| job['steps'] || [] }
    step = steps.find { |candidate| candidate['uses'].to_s.start_with?('infracost/actions/diff@') }
    return ["no diff step, expected #{DIFF_USES}"] unless step

    problems = []
    problems << "uses must be #{DIFF_USES}" unless step['uses'] == DIFF_USES
    problems << "with.version must be #{DIGEST}" unless step.dig('with', 'version') == DIGEST
    commented = text.match?(/uses:\s*#{Regexp.escape(DIFF_USES)}\s+# v5\.0\.2\s*$/)
    problems << 'the comment must be # v5.0.2' unless commented
    problems
  end

  # Problems of the diff step's with keys (r2, finding S5).
  def diff_with_problems(step)
    keys = (step['with'] || {}).keys.sort
    keys == DIFF_WITH_KEYS ? [] : ["with keys must be #{DIFF_WITH_KEYS.join(', ')}, found #{keys.join(', ')}"]
  end

  # The problems of a parsed infracost.yml (r4). Version 0.3 ignores a
  # misspelled nested key, so the spelling is checked here.
  def infracost_problems(data)
    return ['the file is not a mapping'] unless data.is_a?(Hash)

    problems = []
    problems << 'top-level keys must be version and projects' unless data.keys.sort == %w[projects version]
    problems << 'version must be the string 0.3' unless data['version'] == '0.3'
    projects = data['projects']
    return problems << 'projects must hold two entries' unless projects.is_a?(Array) && projects.size == 2

    PROJECTS.each_with_index { |(name, file), index| problems.concat(project_problems(projects[index], name, file)) }
    problems
  end

  def project_problems(project, name, file)
    return ["#{name}: the project is not a mapping"] unless project.is_a?(Hash)

    problems = []
    problems << "#{name}: keys must be #{PROJECT_KEYS.join(', ')}" unless project.keys.sort == PROJECT_KEYS
    problems << "#{name}: name is wrong" unless project['name'] == name
    problems << "#{name}: path is wrong" unless project['path'] == 'infra/terraform/greeter-http'
    problems << "#{name}: type is wrong" unless project['type'] == 'terraform'
    unless project['terraform'] == { 'var_files' => [file] }
      problems << "#{name}: terraform must be only var_files [#{file}]"
    end
    problems
  end
end
