# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'pathname'
require 'rbconfig'
require_relative '../support/plan_workflow'

# Red tests for the plan-on-pull-request change (capability:
# plan-on-pull-request).
#
# Static reads of .github/workflows/plan.yml (design.md, Workflow outline, D3,
# D5, D9, D10): triggers, jobs, step order, permissions, pins and where values
# go. The steps themselves run in plan_workflow_steps_spec.rb. Nothing here
# reaches AWS or GitHub.
RSpec.describe 'Plan workflow' do
  include PlanWorkflow
  include PlanWorkflow::Steps

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:plan_permissions) do
    { 'contents' => 'read', 'id-token' => 'write', 'issues' => 'read', 'pull-requests' => 'read' }
  end

  # The relevant files of design.md D10 other than the service root itself.
  RELEVANT_FILES = %w[bin/tf-plan-check bin/package-lambda .github/workflows/plan.yml docs/slos.yaml].freeze
  ALLOWED_ACTIONS = %w[actions/checkout ruby/setup-ruby hashicorp/setup-terraform
                       aws-actions/configure-aws-credentials].freeze
  # A command that runs a file under pr/: at the start of a command, or after
  # an interpreter, and not as an argument such as -chdir=pr/... or a path to
  # compare.
  EXEC_UNDER_PR = %r{
    (?:^|[;&|(`]|\$\()\s*(?:(?:bash|sh|ruby|source|exec|\.)\s+)?"?(?:\./|\$\{?GITHUB_WORKSPACE\}?/)?pr/
  }x
  FORBIDDEN_IN_COMMENT = %r{\b(?:terraform|aws|ruby|git)\b|bin/|pr/}

  # [function, first argument] of each templatefile or file* call of a
  # Terraform text, comments removed.
  def file_reads(text)
    code = text.gsub(%r{^\s*(?:#|//).*$}, '')
    code.scan(/\b(templatefile|file\w*)\(\s*("(?:[^"\\]|\\.)*"|[^,)]+)/).map { |function, arg| [function, arg.strip] }
  end

  # The repository path a read resolves to, :lambda_zip, or nil when its path
  # is not a literal built from ${path.module}.
  def read_target(argument)
    return :lambda_zip if argument == 'var.lambda_zip'

    relative = argument[%r{\A"\$\{path\.module\}/([^"$]*)"\z}, 1]
    return nil unless relative

    absolute = File.expand_path(relative, File.join(repo_root, PlanWorkflow::SERVICE_ROOT))
    Pathname(absolute).relative_path_from(Pathname(repo_root)).to_s
  end

  # The reads of a text that are neither var.lambda_zip, nor a file under the
  # service root, nor a file named in the listed text.
  def outside_reads(text, listed)
    file_reads(text).reject do |_function, argument|
      target = read_target(argument)
      target == :lambda_zip ||
        (target.is_a?(String) && (target.start_with?("#{PlanWorkflow::SERVICE_ROOT}/") || listed.include?(target)))
    end
  end

  def relevance_text
    steps = plan_steps
    step = steps[relevance_index(steps)]
    [step['run'], *env_values(step)].join("\n")
  end

  def comparable(job)
    JSON.generate(job.slice('permissions', 'runs-on', 'env', 'steps', 'outputs')).gsub(/\b(?:stage|prod)\b/, 'ENV')
  end

  def pins(path) = File.read(path).scan(%r{uses:\s*([\w./-]+)@(\h{40})}).uniq

  describe 'requirement: the workflow plans pull requests that change the Terraform root' do
    it 'runs on every pull_request of the five types with no path filter, permissions {} and one run per PR',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'triggers-paths-and-permissions' do
      data = workflow
      on = triggers(data)

      expect(on.keys).to eq(['pull_request'])
      expect(on['pull_request']['types']).to contain_exactly('opened', 'synchronize', 'reopened', 'labeled',
                                                             'unlabeled')
      expect(on['pull_request'].keys).not_to include('paths', 'paths-ignore')
      expect(data['permissions']).to eq({})
      expect(data.dig('concurrency', 'group').to_s).to include('github.event.pull_request.number')
      expect(data.dig('concurrency', 'cancel-in-progress')).to be(true)
    end

    it 'finds every file the service root reads in the relevant list and catches a read outside it',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'every-file-the-root-reads-is-in-the-relevant-list' do
      samples = { 'a read outside the list' => 'x = file("${path.module}/../../../README.md")',
                  'a read through another variable' => 'x = file(var.policy_path)',
                  'a templatefile read outside the list' => 'x = templatefile("${path.module}/../../../a.tpl", {})' }
      caught = samples.reject { |_label, text| outside_reads(text, RELEVANT_FILES.join("\n")).any? }
      expect(caught.keys).to eq([]), 'the check missed these reads'

      root_text = Dir[File.join(repo_root, PlanWorkflow::SERVICE_ROOT, '*.tf')].map { |path| File.read(path) }.join
      expect(file_reads(root_text).map(&:last)).to include('"${path.module}/../../../docs/slos.yaml"', 'var.lambda_zip')
      listed = relevance_text
      expect(listed).to include("#{PlanWorkflow::SERVICE_ROOT}/", *RELEVANT_FILES)
      expect(outside_reads(root_text, listed)).to eq([])
    end
  end

  describe 'requirement: each environment is planned at the pull request head with the deployed release' do
    it 'has exactly two plan jobs, equal but for the environment, with the decided permissions',
       requirement: 'each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release',
       scenario: 'jobs-are-named-and-limited' do
      role_jobs = jobs.values.select do |job|
        steps_of(job).any? { |step| step.dig('with', 'role-to-assume') == PlanWorkflow::PLAN_ROLE }
      end
      expect(role_jobs.map { |job| job['name'] }).to contain_exactly(PlanWorkflow::STAGE_NAME, PlanWorkflow::PROD_NAME)

      stage = plan_job('stage')
      prod = plan_job('prod')
      [stage, prod].each do |job|
        expect(job['permissions']).to eq(plan_permissions), "#{job['name']} permissions"
        expect(job.keys).not_to include('environment', 'strategy')
      end
      expect(comparable(stage)).to eq(comparable(prod))
    end

    it 'runs the steps of a plan job in the decided order',
       requirement: 'each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release',
       scenario: 'steps-run-in-the-decided-order' do
      steps = plan_steps
      named = ->(what, name) { index_in(steps, what) { |step| step['name'] == name } }
      order = [fork_index(steps), relevance_index(steps), role_check_index(steps), base_checkout_index(steps),
               head_checkout_index(steps), lock_check_index(steps),
               uses_index(steps, 'sets up Ruby', 'ruby/setup-ruby'),
               uses_index(steps, 'sets up Terraform', 'hashicorp/setup-terraform'),
               named.call('installs conftest', 'Install conftest'), credentials_index(steps),
               base_init_index(steps), outputs_index(steps), package_index(steps), pr_init_index(steps),
               plan_index(steps),
               named.call('checks the plan against the policies', 'Check the plan against the policies'),
               approval_index(steps), gate_index(steps)]

      expect(order).to eq(order.sort.uniq), "the plan job steps are out of order: #{order}"
      expect(steps.size).to eq(order.size), 'the plan job has steps the decided order does not name'
      [order[3], order[4]].each { |i| expect(steps[i].dig('with', 'persist-credentials')).to be(false) }
      [order[10], order[13]].each do |i|
        expect(steps[i]['run']).to include('-backend-config=backend/stage.hcl', '-lockfile=readonly')
      end
      expect("#{steps[order[10]]['run']} #{steps[order[10]]['working-directory']}").to include(PlanWorkflow::SERVICE_ROOT)
      expect(steps[order[11]]['run']).to include('output -raw release_tag', 'output -raw root_ref')
      expect(steps[order[12]]['run']).to match(%r{\$\{?GITHUB_WORKSPACE\}?/tmp/lambda-release\.zip})
    end

    it 'runs the gate and the packager from the base checkout and nothing under pr/',
       requirement: 'each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release',
       scenario: 'tools-come-from-the-base-commit' do
      steps = plan_steps
      expect(steps[head_checkout_index(steps)].dig('with', 'path')).to eq('pr')
      expect(steps[base_checkout_index(steps)].dig('with', 'path').to_s).to match(%r{\A\.?/?\z})
      tools = [steps[gate_index(steps)]['run'], steps[package_index(steps)]['run']]
      expect(tools.grep(%r{pr/bin/})).to eq([])
      expect(steps.filter_map { |step| step['run'] }.grep(EXEC_UNDER_PR)).to eq([])
    end
  end

  describe 'requirement: plan output goes only to a file' do
    it 'uses only the four actions and uploads no artifact',
       requirement: 'plan-output-goes-only-to-a-file',
       scenario: 'no-artifact-is-uploaded' do
      actions = all_steps.filter_map { |step| step['uses']&.split('@')&.first }.uniq
      expect(actions).not_to be_empty
      expect(actions - ALLOWED_ACTIONS).to eq([])
      expect(run_bodies.grep(/\bgh\s+(?:run|release)\b/)).to eq([])
      expect(run_bodies.grep(/\bgh\s+api\b[^\n]*(?:=@|--input\s+(?!-(?:\s|$)))/)).to eq([])
    end
  end

  describe 'requirement: one comment per pull request is written by a job with no AWS access' do
    it 'gives the comment job only pull-requests: write, no action, and the reports only through env',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'the-comment-job-has-no-aws-access-and-runs-no-pull-request-code' do
      job = comment_job
      expect(job['needs']).to contain_exactly(job_id_named(PlanWorkflow::STAGE_NAME),
                                              job_id_named(PlanWorkflow::PROD_NAME))
      expect(job['permissions']).to eq('pull-requests' => 'write')
      expect(job).not_to have_key('environment')
      expect(steps_of(job).filter_map { |step| step['uses'] }).to eq([])
      bodies = steps_of(job).filter_map { |step| step['run'] }
      expect(bodies).not_to be_empty
      expect(bodies.grep(FORBIDDEN_IN_COMMENT)).to eq([])
      values = [*(job['env'] || {}).values.map(&:to_s), *steps_of(job).flat_map { |step| env_values(step) }]
      expect(values.grep(/needs\.[\w-]+\.outputs\.report/).size).to eq(2)
    end

    it 'runs the comment job after a failed plan job, but not on cancel or for a fork',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'the-comment-job-runs-after-a-failed-plan-job' do
      guard = condition(comment_job['if'])

      expect(guard).to include('!cancelled()')
      expect(guard).to match(/github\.event\.pull_request\.head\.repo\.full_name\s*==\s*github\.repository\b/)
      expect(guard).not_to match(/\balways\(\)/)
    end
  end

  describe 'requirement: every action is pinned and any error fails the job' do
    it 'pins every action to the SHA drift.yml uses',
       requirement: 'every-action-is-pinned-and-any-error-fails-the-job',
       scenario: 'every-action-is-pinned-to-a-commit-sha' do
      workflow
      script = File.join(repo_root, 'bin', 'check-action-pins')
      output, status = Open3.capture2e(RbConfig.ruby, script, '.github/workflows/plan.yml', chdir: repo_root)
      expect(status.success?).to be(true), output

      plan = pins(plan_path)
      expect(plan).not_to be_empty
      expect(plan - pins(File.join(repo_root, '.github', 'workflows', 'drift.yml'))).to eq([])
    end

    it 'runs bash, has no continue-on-error and no always, failure or cancelled in a plan job',
       requirement: 'every-action-is-pinned-and-any-error-fails-the-job',
       scenario: 'a-step-error-fails-the-job' do
      data = workflow
      expect(data.dig('defaults', 'run', 'shell')).to eq('bash')
      holders = [data, *data.fetch('jobs', {}).values, *all_steps(data)].select do |item|
        item.key?('continue-on-error')
      end
      expect(holders).to eq([])
      guards = %w[stage prod].flat_map { |env| plan_steps(env).map { |step| condition(step['if']) } }
      expect(guards.grep(/\b(?:always|failure|cancelled)\(\)/)).to eq([])
      expect(plan_steps[gate_index(plan_steps)].fetch('run').rstrip).to end_with('exit "${gate}"')
    end

    it 'interpolates no expression into a run body and passes values through env',
       requirement: 'every-action-is-pinned-and-any-error-fails-the-job',
       scenario: 'values-reach-the-shell-only-through-env' do
      expect(run_bodies).not_to be_empty
      expect(run_bodies.grep(/\$\{\{/)).to eq([])
      values = all_steps.flat_map { |step| env_values(step) }
      expect(values.grep(/\$\{\{\s*(?:github\.event|vars\.|needs\.|steps\.)/)).not_to be_empty
    end
  end
end
