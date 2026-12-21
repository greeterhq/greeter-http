# frozen_string_literal: true

require 'open3'
require 'tmpdir'
require 'yaml'

# Reads .github/workflows/cost.yml for the cost-on-pull-request specs
# (spec/workflows/cost_workflow_spec.rb and cost_token_spec.rb). Steps are found
# by name or by what they use, never by position alone. Every finder fails the
# example with a message when cost.yml, or what it looks for, is missing. The
# check step runs sealed, as spec/support/plan_step_runner.rb runs plan steps:
# unsetenv_others, a PATH of /usr/bin:/bin, a temporary HOME and GITHUB_OUTPUT,
# and only the step's own env. Nothing reaches AWS, GitHub or Docker.
module CostWorkflow
  CHECK_NAME = 'Check the Infracost token'
  TOKEN_EXPRESSION = "${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN != '' }}"
  API_KEY_EXPRESSION = '${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN }}'
  NOTICE = '::notice::The Infracost token is empty (a fork or Dependabot pull request, ' \
           'or the secret is not set), so the cost estimate is skipped.'
  ENV_PREFIXES = %w[AWS_ TF_VAR_ GIT_].freeze

  def repo_root = File.expand_path('../..', __dir__)

  def cost_path = File.join(repo_root, '.github', 'workflows', 'cost.yml')

  # Stops the example with one clean failure, also inside :aggregate_failures.
  def missing!(message) = raise(RSpec::Expectations::ExpectationNotMetError, message)

  def cost_text
    missing!('.github/workflows/cost.yml is missing') unless File.exist?(cost_path)
    File.read(cost_path)
  end

  def cost_workflow = YAML.safe_load(cost_text, aliases: false)

  def triggers_of(data) = data['on'] || data[true]

  def cost_job
    jobs = cost_workflow.fetch('jobs', {})
    missing!("cost.yml has #{jobs.size} jobs, expected 1") unless jobs.size == 1
    jobs.values.first
  end

  def cost_steps = cost_job.fetch('steps', [])

  def step_named(name)
    step = cost_steps.find { |candidate| candidate['name'] == name }
    missing!("cost.yml has no step named #{name}") unless step
    step
  end

  def check_step = step_named(CHECK_NAME)

  def diff_step
    step = cost_steps.find { |candidate| candidate['uses'].to_s.start_with?('infracost/actions/diff@') }
    missing!('cost.yml has no step that uses infracost/actions/diff') unless step
    step
  end

  def checkout_steps = cost_steps.select { |step| step['uses'].to_s.start_with?('actions/checkout@') }

  # Every env name at the workflow, job and step level.
  def env_names(data = cost_workflow)
    job_maps = data.fetch('jobs', {}).values.flat_map { |job| [job['env'], *(job['steps'] || []).map { |s| s['env'] }] }
    [data['env'], *job_maps].compact.flat_map(&:keys).map(&:to_s)
  end

  # Runs the check step's run body. has_token nil leaves HAS_TOKEN unset.
  def run_check(has_token)
    step = check_step
    Dir.mktmpdir do |dir|
      output = File.join(dir, 'github_output')
      File.write(output, '')
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => dir, 'GITHUB_OUTPUT' => output }
      env['HAS_TOKEN'] = has_token unless has_token.nil?
      stdout, stderr, status = Open3.capture3(env, '/bin/bash', '-e', '-o', 'pipefail', '-c', step['run'].to_s,
                                              chdir: dir, unsetenv_others: true)
      { stdout: stdout, stderr: stderr, exit: status.exitstatus, output: File.read(output) }
    end
  end
end
