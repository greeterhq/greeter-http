# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require_relative 'plan_step_runner'

# Runs the install, policy or gate step of a plan job of
# .github/workflows/plan.yml sealed (policy-on-pull-request, tasks.md 1.1).
#
# It builds on spec/support/plan_step_runner.rb, which it does not edit, and
# differs in three ways: HOME, the workspace and RUNNER_TEMP are three separate
# temporary directories; PATH is a decoy directory, then /usr/bin:/bin; and the
# stub spec/fixtures/policy_step/bin/conftest is copied to
# $RUNNER_TEMP/conftest/conftest. The decoy directory holds a `conftest` that
# leaves a marker, to show that the step calls the binary by its path and not
# through PATH. The including group includes PlanWorkflow, PlanWorkflow::Steps
# and PlanStepRunner. Nothing reaches AWS or GitHub.
module PolicyStepRunner
  CONFTEST_STUB = File.expand_path('../fixtures/policy_step/bin/conftest', __dir__)
  INSTALL_NAME = 'Install conftest'
  POLICY_NAME = 'Check the plan against the policies'
  PLAN_JSON = '{"resource_changes":[]}'

  def named_index(steps, name) = index_in(steps, "is named #{name}") { |step| step['name'] == name }

  def install_index(steps) = named_index(steps, INSTALL_NAME)

  def policy_index(steps) = named_index(steps, POLICY_NAME)

  # The JSON conftest prints for `--output json`, with one failure per message.
  def conftest_json(*messages, filename: 'plan.json')
    JSON.generate([{ 'filename' => filename, 'namespace' => 'main', 'successes' => 0,
                     'failures' => messages.map { |msg| { 'msg' => msg } } }])
  end

  # The run body with line continuations joined, for reading a command as text.
  def joined_run(step) = step['run'].to_s.gsub(/\\\n\s*/, ' ')

  def decoded_report(result)
    Base64.strict_decode64(outputs(result[:github_output])['report'].to_s).force_encoding('UTF-8')
  end

  # Runs the policy step of a plan job with a stubbed conftest.
  def policy_run(environment, **)
    steps = plan_steps(environment)
    run_policy_step(steps[policy_index(steps)], environment, **)
  end

  # Runs the gate step of a plan job with the stub bin/tf-plan-check, and
  # `policy_text` as tmp/policy-<env>.txt (no file when nil). Options:
  # exit_code, blocked and approved.
  def gate_policy_run(environment, policy_text, report:, **gate)
    steps = plan_steps(environment)
    fakes = { 'FAKE_REPORT' => report, 'FAKE_BLOCKED' => gate.fetch(:blocked, ''),
              'FAKE_GATE_EXIT' => gate.fetch(:exit_code, '0') }
    run_policy_step(steps[gate_index(steps)], environment, approved: gate.fetch(:approved, 'false'), fakes: fakes,
                                                           files: { "tmp/policy-#{environment}.txt" => policy_text })
  end

  # Options: conftest (nil for no conftest file, or { exit:, stdout:, stderr: }
  # for the stub), files ({ relative path in the workspace => text, or nil for
  # none }), env (more variables for the step), approved and fakes.
  def run_policy_step(step, environment, **options)
    expect(step).not_to be_nil, 'no step to run'
    Dir.mktmpdir do |root|
      dirs = policy_dirs(root, environment)
      install_conftest_stub(dirs, options[:conftest]) if options[:conftest]
      options.fetch(:files, {}).each { |name, text| write_workspace_file(dirs[:workspace], name, text) }
      out, status = execute_step(step, dirs, options)
      collect_policy(dirs, environment).merge(exit: status.exitstatus, output: out.dup.force_encoding('UTF-8'))
    end
  end

  def execute_step(step, dirs, options)
    values = PlanStepRunner::DEFAULTS.merge(approved: options.fetch(:approved, 'false'))
    sealed = sealed_env(step, dirs[:workspace], values)
             .merge('HOME' => dirs[:home], 'RUNNER_TEMP' => dirs[:runner_temp],
                    'PATH' => "#{dirs[:decoy]}:/usr/bin:/bin")
             .merge(options.fetch(:env, {})).merge(options.fetch(:fakes, {}))
    Open3.capture2e(sealed, '/bin/bash', '-e', '-o', 'pipefail', '-c', step['run'].to_s,
                    chdir: dirs[:workspace], unsetenv_others: true)
  end

  def policy_dirs(root, environment)
    dirs = %i[workspace home runner_temp decoy].to_h { |name| [name, File.join(root, name.to_s)] }
    dirs.each_value { |dir| FileUtils.mkdir_p(dir) }
    prepare_workspace(dirs[:workspace])
    FileUtils.mkdir_p(File.join(dirs[:workspace], 'policy', 'plan'))
    File.write(File.join(dirs[:workspace], 'tmp', "plan-#{environment}.json"), PLAN_JSON)
    dirs.merge(decoy_log: File.join(root, 'decoy.log')).tap { |all| write_decoy(all) }
  end

  def write_decoy(dirs)
    path = File.join(dirs[:decoy], 'conftest')
    File.write(path, "#!/bin/sh\necho decoy >> '#{dirs[:decoy_log]}'\nexit 0\n")
    File.chmod(0o755, path)
  end

  def install_conftest_stub(dirs, answer)
    dir = File.join(dirs[:runner_temp], 'conftest')
    FileUtils.mkdir_p(dir)
    FileUtils.cp(CONFTEST_STUB, File.join(dir, 'conftest'))
    File.chmod(0o755, File.join(dir, 'conftest'))
    { exit: 0, stdout: '', stderr: '' }.merge(answer).each do |key, value|
      File.write(File.join(dir, "stub.#{key}"), value.to_s)
    end
  end

  def write_workspace_file(workspace, name, text)
    return if text.nil?

    path = File.join(workspace, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # Everything the examples read, taken before the temporary directories go.
  def collect_policy(dirs, environment)
    read = ->(path) { File.exist?(path) ? File.read(path, encoding: 'UTF-8') : nil }
    workspace = ->(name) { read.call(File.join(dirs[:workspace], name)) }
    files = { policy_text: 'txt', policy_json: 'json', policy_err: 'err' }.transform_values do |ext|
      workspace.call("tmp/policy-#{environment}.#{ext}")
    end
    files.merge(summary: workspace.call('summary.md').to_s, github_output: workspace.call('github_output').to_s,
                tools_log: workspace.call('tools.log').to_s, decoy_ran: File.exist?(dirs[:decoy_log]),
                workspace: dirs[:workspace], step_home: dirs[:home]).merge(collect_stub(dirs, read))
  end

  # What the stub conftest recorded; nil values when it did not run.
  def collect_stub(dirs, read)
    stub = ->(name) { read.call(File.join(dirs[:runner_temp], 'conftest', "stub.#{name}")) }
    home = stub.call('home')
    { conftest_args: stub.call('args')&.lines&.map(&:chomp), conftest_env: parse_env(stub.call('env')),
      conftest_home: home, conftest_home_listing: stub.call('home_listing'),
      conftest_home_removed: home ? !File.exist?(home) : nil }
  end

  def parse_env(text)
    return nil unless text

    text.lines.to_h { |line| line.chomp.split('=', 2) }
  end
end
