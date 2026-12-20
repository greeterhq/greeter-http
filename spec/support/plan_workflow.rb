# frozen_string_literal: true

require 'yaml'

# Reads .github/workflows/plan.yml for the plan-on-pull-request specs
# (spec/workflows/plan_workflow_spec.rb and plan_workflow_steps_spec.rb).
# Jobs are found by name or permissions, steps by what they run or use, never
# by id. Every finder fails the example with a message when plan.yml, or what
# it looks for, is missing. The including example group defines repo_root.
module PlanWorkflow
  STAGE_NAME = 'Terraform plan (stage)'
  PROD_NAME = 'Terraform plan (prod)'
  SERVICE_ROOT = 'infra/terraform/greeter-http'
  PR_ROOT = "pr/#{SERVICE_ROOT}".freeze
  MARKER = '<!-- greeter-http-terraform-plan -->'
  PLAN_ROLE = '${{ vars.AWS_PLAN_ROLE_ARN }}'

  def plan_path = File.join(repo_root, '.github', 'workflows', 'plan.yml')

  def workflow
    expect(File.exist?(plan_path)).to be(true), '.github/workflows/plan.yml is missing'
    YAML.safe_load_file(plan_path, aliases: false)
  end

  def triggers(data) = data['on'] || data[true]

  def jobs = workflow.fetch('jobs', {})

  def job_id_named(name)
    id = jobs.find { |_id, job| job['name'] == name }&.first
    expect(id).not_to be_nil, "plan.yml has no job named #{name}"
    id
  end

  def plan_job(environment = 'stage') = jobs.fetch(job_id_named(environment == 'prod' ? PROD_NAME : STAGE_NAME))

  def plan_steps(environment = 'stage') = steps_of(plan_job(environment))

  def comment_job
    found = jobs.find { |_id, job| job.dig('permissions', 'pull-requests') == 'write' }
    expect(found).not_to be_nil, 'plan.yml has no job with pull-requests: write'
    found.last
  end

  def steps_of(job) = job.fetch('steps', [])

  def all_steps(data = workflow) = data.fetch('jobs', {}).values.flat_map { |job| steps_of(job) }

  def run_bodies(data = workflow) = all_steps(data).filter_map { |step| step['run'] }

  def env_values(step) = (step['env'] || {}).values.map(&:to_s)

  def condition(raw) = raw.to_s.gsub(/\$\{\{|\}\}/, '').gsub(/\s+/, ' ').strip

  def index_in(steps, what, &)
    index = steps.index(&)
    expect(index).not_to be_nil, "the plan job has no step that #{what}"
    index
  end

  def run_index(steps, what, pattern) = index_in(steps, what) { |step| step['run'].to_s.match?(pattern) }

  def uses_index(steps, what, action) = index_in(steps, what) { |step| step['uses'].to_s.start_with?("#{action}@") }

  # The text between a fence line of three or more backticks and the next
  # line of exactly that fence: [fence, body] pairs.
  def fenced_blocks(text) = text.scan(/^(`{3,})[^`\n]*\n(.*?)^\1[ \t]*$/m)

  # A fence is safe when it is longer than every backtick run inside it.
  def safe_fence?(fence, body) = fence.length > (body.scan(/`+/).map(&:length).max || 0)

  # Finds each step of a plan job by what it runs or uses.
  module Steps
    def fork_index(steps) = run_index(steps, 'writes fork=', /\bfork=/)
    def relevance_index(steps) = run_index(steps, 'lists the changed files', %r{pulls/\S*files})
    def lock_check_index(steps) = run_index(steps, 'compares the lock files', /\.terraform\.lock\.hcl/)
    def outputs_index(steps) = run_index(steps, 'reads the release outputs', /output -raw release_tag/)
    def package_index(steps) = run_index(steps, 'runs bin/package-lambda', %r{bin/package-lambda})
    def approval_index(steps) = run_index(steps, 'looks up the approval', %r{collaborators/})
    def gate_index(steps) = run_index(steps, 'runs the gate', /tf-plan-check --pull-request/)

    def role_check_index(steps)
      index_in(steps, 'checks AWS_PLAN_ROLE_ARN') { |step| step['run'] && env_values(step).include?(PLAN_ROLE) }
    end

    def credentials_index(steps)
      uses_index(steps, 'configures AWS credentials', 'aws-actions/configure-aws-credentials')
    end

    def base_checkout_index(steps) = checkout_index(steps, 'pull_request.base.sha')
    def head_checkout_index(steps) = checkout_index(steps, 'pull_request.head.sha')

    def checkout_index(steps, ref)
      index_in(steps, "checks out #{ref}") do |step|
        step['uses'].to_s.start_with?('actions/checkout@') && step.dig('with', 'ref').to_s.include?(ref)
      end
    end

    def base_init_index(steps)
      index_in(steps, 'runs terraform init of the base root') do |step|
        step['run'].to_s.match?(/terraform\b.*\binit\b/) && !step['run'].include?('pr/')
      end
    end

    def pr_init_index(steps)
      index_in(steps, 'runs terraform init of pr/') do |step|
        step['run'].to_s.match?(/terraform\b.*\binit\b/) && step['run'].include?("-chdir=#{PR_ROOT}")
      end
    end

    def plan_index(steps)
      index_in(steps, 'runs terraform plan') do |step|
        step['run'].to_s.match?(/\bplan\b/) && step['run'].include?('-lock=false')
      end
    end
  end
end
