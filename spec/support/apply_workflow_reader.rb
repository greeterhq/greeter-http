# frozen_string_literal: true

require 'yaml'

# Reads .github/workflows/apply.yml for the apply-on-merge specs (tasks.md,
# group 1). Jobs are found by name, steps by what they run, never by id or
# position. Every finder fails the example with a clear message when apply.yml,
# a job or a step is missing, so a missing workflow is an expectation failure
# and never a NoMethodError. The including example group defines repo_root.
module ApplyWorkflowReader
  SERVICE_ROOT = 'infra/terraform/greeter-http'
  MERGE_ROOT = "merge/#{SERVICE_ROOT}".freeze
  MARKER = '<!-- greeter-http-terraform-plan -->'
  EMPTY_DIGEST = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'

  # The words after `terraform`, as a pattern for one command line.
  TERRAFORM = ->(word) { /\bterraform\b[^\n|;&]*\s#{word}(?=\s|\z)/ }

  # key => [what the step does, pattern of its run body]. The run body has its
  # comment lines removed and its line continuations joined.
  FINDERS = {
    lookup: ['looks up the merged pull request', %r{commits/\S*pulls}],
    tree: ['compares the merge tree and the head tree', %r{git/commits/}],
    approval: ['looks up the approval label', %r{collaborators/}],
    gate: ['runs bin/tf-plan-check --pull-request', /tf-plan-check\s+--pull-request/],
    policy: ['runs conftest', %r{conftest/conftest}],
    policy_result: ['classifies the policy result', /policy: pass/],
    before: ['checks github.event.before is 40 lowercase hex characters', /\[0-9a-f\]\{40\}/],
    digest: ['checks the plan digest against the plan comment', /Planned commit/],
    empty: ['checks for an empty plan', /#{EMPTY_DIGEST}/],
    init: ['runs terraform init', TERRAFORM.call('init')],
    output: ['reads release_tag from state', /\boutput\s+-raw\s+release_tag/],
    package: ['runs bin/package-lambda', %r{bin/package-lambda}],
    plan: ['runs terraform plan', TERRAFORM.call('plan')],
    show: ['runs terraform show', TERRAFORM.call('show')],
    apply: ['runs terraform apply', TERRAFORM.call('apply')],
    summary: ['writes the Applied summary line', /\bApplied\b/]
  }.freeze

  # APPLY_WORKFLOW points the specs at another file, as CI_WORKFLOW does in
  # security_ci_spec.rb; unset, it is .github/workflows/apply.yml.
  def apply_path = ENV.fetch('APPLY_WORKFLOW') { File.join(repo_root, '.github', 'workflows', 'apply.yml') }

  def apply_workflow
    expect(File.exist?(apply_path)).to be(true), 'apply.yml is missing (.github/workflows/apply.yml)'
    YAML.safe_load_file(apply_path, aliases: false)
  end

  def apply_triggers(data) = data['on'] || data[true]

  def apply_jobs = apply_workflow.fetch('jobs', {})

  def environments = %w[stage prod]

  def apply_job_id(environment)
    id = apply_jobs.find { |_id, job| job['name'] == "Apply (#{environment})" }&.first
    expect(id).not_to be_nil, "apply.yml has no job named Apply (#{environment})"
    id
  end

  def apply_job(environment) = apply_jobs.fetch(apply_job_id(environment))

  def apply_steps(environment) = apply_job(environment).fetch('steps', [])

  # The run body without comment lines and with line continuations joined.
  def run_text(step)
    step['run'].to_s.lines.reject { |line| line.strip.start_with?('#') }.join.gsub(/\\\n\s*/, ' ')
  end

  def apply_step(environment, key)
    what = FINDERS.fetch(key).first
    step = apply_steps(environment).find { |candidate| step_is?(candidate, key) }
    expect(step).not_to be_nil, "apply.yml job Apply (#{environment}) has no step that #{what}"
    step
  end

  def step_is?(step, key)
    return false unless step['run']

    text = run_text(step)
    case key
    when :policy_result then text.match?(/policy: pass/) && !text.match?(FINDERS.fetch(:policy).last)
    when :summary then text.match?(/\bApplied\b/) && text.include?('GITHUB_STEP_SUMMARY')
    when :before then text.match?(FINDERS.fetch(key).last) && env_passes_before?(step)
    else text.match?(FINDERS.fetch(key).last)
    end
  end

  # Whether the step's env passes ${{ github.event.before }}.
  def env_passes_before?(step)
    (step['env'] || {}).values.any? { |value| value.to_s.gsub(/\s+/, '') == '${{github.event.before}}' }
  end

  def apply_step_index(environment, key)
    step = apply_step(environment, key)
    apply_steps(environment).index(step)
  end

  def credentials_index(environment)
    index = apply_steps(environment).index do |step|
      step['uses'].to_s.start_with?('aws-actions/configure-aws-credentials@')
    end
    expect(index).not_to be_nil, "apply.yml job Apply (#{environment}) has no AWS credentials step"
    index
  end
end
