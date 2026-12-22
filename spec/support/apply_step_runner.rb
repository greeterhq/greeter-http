# frozen_string_literal: true

require 'open3'
require 'tmpdir'
require_relative 'apply_expressions'
require_relative 'apply_workspace'

# Runs steps of .github/workflows/apply.yml sealed, one after another in one
# temporary workspace, as GitHub runs a job: unsetenv_others, PATH the stubs of
# spec/fixtures/apply/bin then /usr/bin:/bin, a temporary HOME, RUNNER_TEMP and
# workspace, and only the step's own env (workflow, job and step env, with its
# `${{ }}` values resolved by spec/support/apply_expressions.rb). A step runs
# only when its `if:` holds; after a failure only a step with always() or
# failure() runs. Only `run:` steps are given, so a `uses:` step never runs.
#
# The workspace is the tools checkout (github.event.before): bin/ holds the
# stubs of spec/fixtures/apply/workspace/bin, and merge/ holds the Terraform
# root of github.sha. $RUNNER_TEMP/conftest/conftest is the stub conftest.
# The stubs gh, terraform, sleep, aws, curl, wget and git log every call to
# tools.log; a call of aws, curl, wget or git fails the example. Nothing
# reaches AWS, GitHub or the network, and sleep returns at once.
# The including group includes ApplyWorkflowReader (for repo_root, the jobs
# and the finders).
module ApplyStepRunner
  include ApplyExpressions
  include ApplyWorkspace

  # Runs `steps` of the job for `environment` in order. Options: values
  # (overrides of ApplyWorkspace::VALUES), fakes (more variables for every
  # step), setup (a lambda called with the directories before the first step)
  # and conftest (what the stub prints: { exit:, stdout:, stderr: }).
  def run_apply_steps(environment, steps, **options)
    Dir.mktmpdir do |root|
      dirs = apply_dirs(root, environment, options.fetch(:conftest, {}))
      options[:setup]&.call(dirs)
      ctx = { values: VALUES.merge(options.fetch(:values, {})), outputs: {}, env: apply_declared_env(environment),
              environment: environment, fakes: options.fetch(:fakes, {}) }
      collect_apply(dirs, execute_steps(steps, dirs, ctx))
    end
  end

  def apply_declared_env(environment)
    apply_workflow.fetch('env', {}).merge(apply_job(environment).fetch('env', {})).transform_keys(&:to_s)
  end

  def execute_steps(steps, dirs, ctx)
    passing = true
    steps.each_with_index.map do |step, index|
      unless condition_holds?(step['if'], ctx, passing)
        next { step: step, ran: false, exit: nil, output: '', github_output: '' }
      end

      outcome = run_one_step(step, index, dirs, ctx)
      passing = false unless outcome[:exit].zero?
      outcome.merge(step: step, ran: true)
    end
  end

  def run_one_step(step, index, dirs, ctx)
    files = %w[output env].to_h { |kind| [kind, File.join(dirs[:root], "#{kind}-#{index}")] }
    files.each_value { |path| File.write(path, '') }
    env = step_env(step, dirs, ctx).merge('GITHUB_OUTPUT' => files['output'], 'GITHUB_ENV' => files['env'])
    output, status = Open3.capture2e(env, '/bin/bash', '--noprofile', '--norc', *shell_flags(step, ctx), '-c',
                                     step['run'].to_s, chdir: dirs[:workspace], unsetenv_others: true)
    record_outputs(step, files, ctx)
    { exit: status.exitstatus, output: output.dup.force_encoding('UTF-8'), github_output: File.read(files['output']) }
  end

  # A step with `shell: bash` (or the job or workflow default) runs with pipefail, as GitHub does.
  def shell_flags(step, ctx)
    shell = step['shell'] || apply_job(ctx[:environment]).dig('defaults', 'run', 'shell') ||
            apply_workflow.dig('defaults', 'run', 'shell')
    shell == 'bash' ? ['-e', '-o', 'pipefail'] : ['-e']
  end

  def step_env(step, dirs, ctx)
    declared = apply_declared_env(ctx[:environment]).merge((step['env'] || {}).transform_keys(&:to_s))
    resolved = declared.transform_values { |value| resolve_expression(value, ctx) }
    later = ctx[:env].select { |key, _value| key.match?(/\A[A-Z_]+\z/) && !declared.key?(key) }
    resolved.merge(later, base_env(dirs, ctx), fake_env(dirs, ctx), ctx[:fakes])
  end

  # key=value lines of a step's GITHUB_OUTPUT and GITHUB_ENV files.
  def record_outputs(step, files, ctx)
    pairs = ->(path) { File.read(path).lines.filter_map { |line| line.chomp.split('=', 2) if line.include?('=') } }
    (ctx[:outputs][step['id']] ||= {}).merge!(pairs.call(files['output']).to_h) if step['id']
    ctx[:env].merge!(pairs.call(files['env']).to_h)
  end

  def step_result(result, step) = result[:steps].find { |entry| entry[:step] == step }

  def tool_lines(result, tool) = result[:log].lines.map(&:chomp).select { |line| line.start_with?("#{tool} ") }

  def terraform_calls(result) = tool_lines(result, 'terraform')

  def sleeps(result) = result[:log].lines.count { |line| line.chomp == 'sleep 10' }

  def gh_calls_to(result, fragment) = result[:gh_calls].lines.count { |line| line.include?(fragment) }
end
