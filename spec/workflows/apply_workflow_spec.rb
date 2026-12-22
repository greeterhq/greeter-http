# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'
require 'yaml'
require_relative '../support/plan_workflow'
require_relative '../support/apply_workflow_reader'
require_relative '../support/apply_step_runner'
require_relative '../support/apply_output_checks'

# Red tests for the apply-on-merge change (capability: apply-on-merge,
# tasks.md 1.1).
#
# Static reads of .github/workflows/apply.yml (design.md D1, D2, D8, S3) and of
# plan.yml, whose comment the apply workflow reads (D6). The steps themselves
# run in apply_lookup_steps_spec.rb, apply_plan_step_spec.rb,
# apply_gate_steps_spec.rb and apply_step_spec.rb. Nothing here reaches AWS or
# GitHub. When apply.yml is missing, each example fails with "apply.yml is
# missing" and never with a NoMethodError.
RSpec.describe 'Apply workflow' do
  include PlanWorkflow
  include PlanWorkflow::Steps
  include ApplyWorkflowReader
  include ApplyStepRunner
  include ApplyOutputChecks

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:four_permissions) do
    { 'contents' => 'read', 'id-token' => 'write', 'pull-requests' => 'read', 'issues' => 'read' }
  end

  def pins_of(data)
    all_steps(data).filter_map { |step| step['uses'].to_s.split('@', 2) if step['uses'].to_s.include?('@') }.to_h
  end

  def keeps_no_credentials?(step) = [false, 'false'].include?(step.dig('with', 'persist-credentials'))

  def concurrency_groups(data)
    entries = [data['concurrency'], *data.fetch('jobs', {}).values.map { |job| job['concurrency'] }].compact
    entries.map { |entry| entry.is_a?(Hash) ? entry['group'].to_s : entry.to_s }
  end

  it 'has no trigger but a push to main',
     requirement: 'apply-runs-only-on-a-push-to-main-that-changes-a-relevant-path',
     scenario: 'the-only-trigger-is-a-push-to-main' do
    on = apply_triggers(apply_workflow)

    expect(on.keys).to eq(['push'])
    expect(on['push'].keys.sort).to eq(%w[branches paths])
    expect(on['push']['branches']).to eq(['main'])
    expect(on['push']['paths']).to be_a(Array)
    expect(on['push']['paths']).not_to be_empty
  end

  it 'has the paths of the relevance check of plan.yml',
     requirement: 'apply-runs-only-on-a-push-to-main-that-changes-a-relevant-path',
     scenario: 'the-paths-equal-the-relevant-paths-of-plan-yml' do
    paths = apply_triggers(apply_workflow).dig('push', 'paths')
    steps = plan_steps('stage')
    listed = steps[relevance_index(steps)].dig('env', 'RELEVANT_PATHS').to_s.split
    expected = listed.map { |entry| entry.end_with?('/') ? "#{entry}**" : entry }

    expect(listed.size).to eq(5)
    expect(paths.sort).to eq(expected.sort)
  end

  it 'has a stage job and a prod job that needs it, each assuming its own environment role',
     requirement: 'stage-applies-first-and-prod-applies-after-it-each-in-its-own-environment',
     scenario: 'the-jobs-are-named-ordered-and-tied-to-environments' do
    stage_id = apply_job_id('stage')
    names = apply_jobs.values.map { |job| job['name'] }
    environment_of = lambda do |job|
      job['environment'].is_a?(Hash) ? job['environment']['name'] : job['environment']
    end

    expect(names).to contain_exactly('Apply (stage)', 'Apply (prod)')
    expect(environment_of.call(apply_job('stage'))).to eq('stage')
    expect(environment_of.call(apply_job('prod'))).to eq('prod')
    expect(Array(apply_job('prod')['needs'])).to eq([stage_id])
    environments.each do |environment|
      credentials = apply_steps(environment).find do |step|
        step['uses'].to_s.start_with?('aws-actions/configure-aws-credentials@')
      end
      expect(credentials).not_to be_nil, "Apply (#{environment}) has no AWS credentials step"
      expect(credentials.dig('with', 'role-to-assume')).to eq('${{ vars.AWS_DEPLOY_ROLE_ARN }}')
    end
  end

  it 'grants exactly the four permissions at the workflow level and widens nothing in a job',
     requirement: 'stage-applies-first-and-prod-applies-after-it-each-in-its-own-environment',
     scenario: 'permissions-are-the-four-and-no-job-widens-them' do
    data = apply_workflow

    expect(data['permissions']).to eq(four_permissions)
    data.fetch('jobs').each do |id, job|
      granted = job['permissions'] || {}
      expect(granted).to be_a(Hash), "job #{id} has permissions #{granted.inspect}"
      expect(granted.reject { |name, level| four_permissions[name] == level }).to eq({}), "job #{id} widens them"
    end
  end

  it 'pins every action like plan.yml does and keeps no checkout credentials',
     requirement: 'stage-applies-first-and-prod-applies-after-it-each-in-its-own-environment',
     scenario: 'actions-are-pinned-and-checkouts-keep-no-credentials' do
    data = apply_workflow
    output, status = Open3.capture2e(RbConfig.ruby, File.join(repo_root, 'bin', 'check-action-pins'), apply_path,
                                     chdir: repo_root)
    apply_pins = pins_of(data)
    plan_pins = pins_of(workflow)

    expect(output).to be_empty
    expect(status.success?).to be(true)
    expect(apply_pins.keys).to include('actions/checkout', 'aws-actions/configure-aws-credentials')
    expect(apply_pins.select { |action, ref| plan_pins.key?(action) && plan_pins[action] != ref }).to eq({})
    checkouts = all_steps(data).select { |step| step['uses'].to_s.start_with?('actions/checkout@') }
    expect(checkouts).not_to be_empty
    expect(checkouts.map { |step| step.dig('with', 'persist-credentials') }).to all(satisfy { |v|
      [false, 'false'].include?(v)
    })
  end

  it 'checks out the tools of the commit before the merge and only the root of the merge commit',
     requirement: 'the-stateful-destroy-gate-and-the-policy-check-pass-before-any-apply',
     scenario: 'the-tools-and-policies-come-from-the-commit-before-the-merge' do
    apply_workflow
    environments.each do |environment|
      steps = apply_steps(environment)
      checkouts = steps.select { |step| step['uses'].to_s.start_with?('actions/checkout@') }
      ref = ->(step) { step.dig('with', 'ref').to_s.gsub(/\s+/, '') }
      tools = checkouts.find { |step| ref.call(step) == '${{github.event.before}}' }
      merged = checkouts.find { |step| ref.call(step) == '${{github.sha}}' }
      expect(tools).not_to be_nil, "Apply (#{environment}) does not check out github.event.before"
      expect(merged).not_to be_nil, "Apply (#{environment}) does not check out github.sha"
      expect(tools.dig('with', 'path').to_s).to match(/\A\.?\z/)
      expect(merged.dig('with', 'path')).to eq('merge')
      expect([tools, merged].map { |step| keeps_no_credentials?(step) }).to all(be(true))
      expect_checkout_order(environment, steps, tools, merged)
      expect_before_check(environment)
      bodies = steps.filter_map { |step| run_text(step) if step['run'] }.join("\n")
      expect(bodies).to include('bin/tf-plan-check', 'bin/package-lambda', 'bin/install-conftest', 'policy/plan')
      expect(bodies).not_to match(%r{merge/(?:bin|policy)}), "Apply (#{environment}) uses a tool or policy of merge/"
    end
  end

  # The check of github.event.before, then the checkout into the workspace
  # root (which cleans it, so merge/ must come after), then the checkout into
  # merge/, and only then the lookup and the tree steps.
  def expect_checkout_order(environment, steps, tools, merged)
    positions = [apply_step(environment, :before), tools, merged, apply_step(environment, :lookup),
                 apply_step(environment, :tree)].map { |step| steps.index(step) }

    first_three = positions.first(3)
    expect(first_three).to eq(first_three.sort.uniq),
                           "Apply (#{environment}): the before check, the checkout of before and " \
                           'the checkout of merge/ are out of order'
    expect(positions[2]).to be < positions[3]
    expect(positions[2]).to be < positions[4]
  end

  def invalid_befores
    { 'forty zeros' => '0' * 40, 'an empty value' => '', 'uppercase hex' => 'A' * 40,
      'thirty-nine characters' => 'a' * 39, 'forty-one characters' => "#{'a' * 40}b", 'not hex' => 'z' * 40 }
  end

  # Run sealed: a valid github.event.before passes; 40 zeros, an empty value and
  # a value that is not 40 lowercase hex characters fail with a fixed ::error::
  # line that does not print the value.
  def expect_before_check(environment)
    step = apply_step(environment, :before)
    valid = run_apply_steps(environment, [step])
    expect(valid[:exit]).to eq(0), "Apply (#{environment}): a valid github.event.before failed: #{valid[:output]}"
    invalid_befores.each do |name, value|
      expect_before_refused(run_apply_steps(environment, [step], values: { before: value }), value,
                            "Apply (#{environment}), #{name}")
    end
  end

  def expect_before_refused(result, value, where)
    expect(result[:exit]).to eq(1), "#{where}: exit #{result[:exit]}"
    expect(error_line?(result[:output])).to be(true), "#{where}: no ::error:: line"
    expect(leaked(result[:output], [value].reject(&:empty?))).to eq([]), where
  end

  it 'reads a plan comment that starts with the marker, names the planned commit and holds a digest per environment',
     requirement: 'the-merge-plan-digest-must-equal-the-digest-the-pull-request-was-reviewed-with',
     scenario: 'plan-yml-writes-the-format-the-digest-check-reads' do
    job = comment_job
    run = job['steps'].filter_map { |step| step['run'] }.join("\n")
    marker_env = job['steps'].flat_map { |step| (step['env'] || {}).values }

    expect(marker_env).to include(ApplyWorkflowReader::MARKER)
    expect(run.index('"${MARKER}"')).not_to be_nil
    expect(run.index('Planned commit: %s')).to be > run.index('"${MARKER}"')
    expect(run).to include('Planned commit: %s\n\n\' "${HEAD_SHA}"')
    expect(run).to include('printf \'### %s\n\n\' "$1"')
    expect(run).to include("section 'Terraform plan (stage)'", "section 'Terraform plan (prod)'")
    environments.each do |environment|
      steps = plan_steps(environment)
      expect(steps[gate_index(steps)]['run']).to include('tf-plan-check --pull-request', 'report=')
    end
    expect(File.read(File.join(repo_root, 'bin', 'tf-plan-check'))).to include('plan-digest: ')
  end

  it 'has its own concurrency group that never cancels a running apply and that no other workflow uses',
     requirement: 'applies-queue-in-their-own-group-that-no-other-workflow-shares',
     scenario: 'the-group-is-its-own-and-never-cancels-a-running-apply' do
    data = apply_workflow
    others = Dir.glob(File.join(repo_root, '.github', 'workflows', '*.yml')).reject do |file|
      File.basename(file) == 'apply.yml'
    end
    groups = others.flat_map { |file| concurrency_groups(YAML.safe_load_file(file, aliases: false)) }

    expect(data['concurrency']).to eq('group' => 'apply-on-merge', 'cancel-in-progress' => false)
    expect(others).not_to be_empty
    expect(groups).not_to include('apply-on-merge')
    expect(concurrency_groups(data).join).not_to include('cd-deploy')
  end
end
