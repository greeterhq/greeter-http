# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/plan_workflow'
require_relative '../support/apply_workflow_reader'
require_relative '../support/apply_step_runner'
require_relative '../support/apply_github_data'
require_relative '../support/apply_output_checks'

# Red tests for the apply-on-merge change (capability: apply-on-merge,
# tasks.md 1.4).
#
# Runs the approval lookup, the stateful-destroy gate, the policy step, the
# policy result step and the digest check of each apply job sealed (design.md
# D6, S1, S4), once for stage and once for prod inside each example. A step
# that is missing fails the example with a message. An example that expects a
# failure also checks the fixed ::error:: line and which later steps did not
# run (no apply call, no comment lookup).
RSpec.describe 'Apply gate steps' do
  include PlanWorkflow
  include ApplyWorkflowReader
  include ApplyStepRunner
  include ApplyGithubData
  include ApplyOutputChecks

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:label) { 'allow-stateful-destroy' }
  let(:denial) { 'dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this' }

  def steps_for(environment, *keys) = keys.map { |key| apply_step(environment, key) }.uniq

  def chain(environment, *keys, **) = run_apply_steps(environment, steps_for(environment, *keys), **)

  def conftest_json(*messages)
    JSON.generate([{ 'filename' => 'plan.json', 'namespace' => 'main', 'successes' => 0,
                     'failures' => messages.map { |msg| { 'msg' => msg } } }])
  end

  # What the stub gh knows about the merged pull request, the label events and
  # the two actors: alice-admin is an admin, bob-writer has write access. The
  # label is on the pull request unless there are no events. `failing` lists gh
  # paths that fail.
  def approval_setup(events:, failing: [])
    lambda do |dirs|
      gh_answer(dirs, 'pulls/42', pull_request)
      gh_answer(dirs, 'issues/42/labels', events.empty? ? [] : [{ 'name' => label }])
      gh_answer(dirs, 'issues/42/events', events)
      { 'alice-admin' => 'admin', 'bob-writer' => 'write' }.each do |login, role|
        gh_answer(dirs, "collaborators/#{login}/permission", { 'role_name' => role })
      end
      failing.each { |path| gh_failure(dirs, path) }
    end
  end

  def label_event(kind, login, created_at)
    { 'event' => kind, 'label' => { 'name' => label }, 'actor' => { 'login' => login }, 'created_at' => created_at }
  end

  # name => [whether the gate gets --allow-stateful-destroy, approval_setup arguments]. merged_at is 10:00.
  def approval_cases
    admin = ->(kind, at) { label_event(kind, 'alice-admin', "2026-12-22T#{at}:00Z") }
    writer = ->(kind, at) { label_event(kind, 'bob-writer', "2026-12-22T#{at}:00Z") }
    { 'an admin before merged_at' => [true, { events: [admin.call('labeled', '09:00')] }],
      'an admin after merged_at' => [false, { events: [admin.call('labeled', '11:00')] }],
      'a writer' => [false, { events: [writer.call('labeled', '09:00')] }],
      'no label' => [false, { events: [] }],
      'an admin, removed, added again by a writer' => [false, { events: [admin.call('labeled', '08:00'),
                                                                         admin.call('unlabeled', '08:30'),
                                                                         writer.call('labeled', '09:00')] }],
      'a writer, removed, added again by an admin' => [true, { events: [writer.call('labeled', '08:00'),
                                                                        writer.call('unlabeled', '08:30'),
                                                                        admin.call('labeled', '09:00')] }],
      'a failing events lookup' => [false, { events: [admin.call('labeled', '09:00')],
                                             failing: ['issues/42/events'] }],
      'a failing permission lookup' => [false, { events: [admin.call('labeled', '09:00')],
                                                 failing: ['collaborators/alice-admin/permission'] }] }
  end

  def comments_setup(comments) = ->(dirs) { gh_answer(dirs, 'issues/42/comments', comments) }

  def digest_fakes(environment) = { 'FAKE_DIGEST' => digest_for(environment) }

  def apply_calls(result) = terraform_calls(result).grep(/\sapply(\s|\z)/)

  def expect_stopped_at(result, environment, key, label)
    expect(result[:exit]).to eq(1), "#{environment}, #{label}: exit #{result[:exit]}\n#{result[:output]}"
    expect(result[:failed]).to eq(apply_step(environment, key)), "#{environment}, #{label}: another step failed"
    expect(error_line?(result[:output])).to be(true), "#{environment}, #{label}: no ::error:: line"
    expect(apply_calls(result)).to eq([]), "#{environment}, #{label}: terraform apply ran"
  end

  it 'looks the approval up again and passes the flag only when the last labeler was an admin before merged_at',
     requirement: 'the-stateful-destroy-gate-and-the-policy-check-pass-before-any-apply',
     scenario: 'the-approval-is-looked-up-again-for-the-merged-pull-request' do
    environments.each do |environment|
      approval_cases.each do |name, (flag, arguments)|
        result = chain(environment, :approval, :gate, setup: approval_setup(**arguments),
                                                      fakes: digest_fakes(environment))
        gate = tool_lines(result, 'tf-plan-check').first

        expect(result[:exit]).to eq(0), "#{environment}, #{name}: #{result[:output]}"
        expect(step_result(result, apply_step(environment, :approval))[:exit]).to eq(0), "#{environment}, #{name}"
        expect(step_result(result, apply_step(environment, :gate))[:ran]).to be(true), "#{environment}, #{name}"
        expect(gate).to include('--pull-request')
        expect(gate.include?('--allow-stateful-destroy')).to eq(flag), "#{environment}, #{name}: #{gate}"
        expect(result[:gh_calls].scan(%r{issues/(\d+)/}).flatten.uniq).to eq(['42']), "#{environment}, #{name}"
      end
    end
  end

  it 'stops at a failed gate, a policy denial, a policy error or a bad result file, and runs no later step',
     requirement: 'the-stateful-destroy-gate-and-the-policy-check-pass-before-any-apply',
     scenario: 'a-denied-plan-or-a-failed-gate-applies-nothing' do
    environments.each do |environment|
      plan_policy = plan_steps(environment).find { |step| step['run'].to_s.include?('conftest/conftest') }
      order = %i[approval gate policy policy_result digest empty apply].map { |key| apply_step_index(environment, key) }
      keys = %i[gate policy policy_result digest apply]
      comments = comments_setup([bot_comment(good_comment(environment))])
      fakes = digest_fakes(environment)

      expect(order).to eq(order.sort.uniq), "Apply (#{environment}): the steps are not in the order of design.md D6"
      expect(apply_step(environment, :policy)['run']).to eq(plan_policy['run']),
'the policy step is not the one of plan.yml'

      blocked = fakes.merge('FAKE_GATE_EXIT' => '1', 'FAKE_BLOCKED' => 'aws_dynamodb_table.x: delete')
      gate_failed = chain(environment, *keys, setup: comments, fakes: blocked)
      expect_stopped_at(gate_failed, environment, :gate, 'a failed gate')
      expect(gate_failed[:conftest_ran]).to be(false), "#{environment}: conftest ran after a failed gate"

      denied = chain(environment, *keys, setup: comments, fakes: fakes,
                                         conftest: { exit: 1, stdout: conftest_json(denial) })
      expect(step_result(denied, apply_step(environment, :policy))[:exit]).to eq(0),
'the policy step must exit 0 as in plan.yml'
      expect(denied[:files]).to include("policy: #{denial}")
      expect_stopped_at(denied, environment, :policy_result, 'a denial')

      errored = chain(environment, *keys, setup: comments, fakes: fakes, conftest: { exit: 2, stderr: 'boom' })
      expect(errored[:files]).to include('policy: error')
      expect_stopped_at(errored, environment, :policy_result, 'a policy error')
      [denied, errored].each do |result|
        expect(gh_calls_to(result, 'comments')).to eq(0), "#{environment}: the digest check ran"
      end
      expect_bad_result_files_refused(environment)
      passing = chain(environment, :gate, :policy, :policy_result, fakes: fakes)
      expect(passing[:exit]).to eq(0), "#{environment}: #{passing[:output]}"
    end
  end

  # The policy result step fails on a result file that is missing, empty or
  # not exactly `policy: pass`, `policy: error` or denial lines.
  def expect_bad_result_files_refused(environment)
    variants = { 'no file' => nil, 'an empty file' => '', 'policy: PASS' => "policy: PASS\n",
                 'a second line' => "policy: pass\nextra\n", 'pass and an error' => "policy: pass\npolicy: error\n" }
    variants.each do |name, text|
      setup = lambda do |dirs|
        File.write(File.join(dirs[:workspace], 'tmp', "policy-#{environment}.txt"), text) unless text.nil?
      end
      expect_stopped_at(chain(environment, :policy_result, :apply, setup: setup), environment, :policy_result, name)
    end
  end

  it 'passes the digest check when the comment names the head SHA and holds the same digest, and prints nothing',
     requirement: 'the-merge-plan-digest-must-equal-the-digest-the-pull-request-was-reviewed-with',
     scenario: 'equal-digest-and-head-sha-pass' do
    environments.each do |environment|
      comments = [bot_comment(good_comment(environment), comment_id: 1001),
                  bot_comment('A review comment.', login: 'octocat', comment_id: 1002)]
      result = chain(environment, :gate, :policy, :policy_result, :digest, setup: comments_setup(comments),
                                                                           fakes: digest_fakes(environment))
      digest = step_result(result, apply_step(environment, :digest))

      expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
      expect(digest[:ran]).to be(true)
      expect(digest[:output]).to eq(''), "#{environment}: the digest check printed #{digest[:output].inspect}"
      expect(gh_calls_to(result, 'issues/42/comments')).to be >= 1
    end
  end

  # The comments the digest check must refuse, by what is wrong with them.
  def digest_variants(environment)
    other = digest_for(environment, 'other')
    good = good_comment(environment)
    no_plan = { environment.to_sym => 'No relevant file changed. No plan ran.',
                (environment == 'stage' ? :prod : :stage) => digest_for(environment == 'stage' ? 'prod' : 'stage') }
    { 'a different digest' => [bot_comment(good_comment(environment, digests: other))],
      'another head SHA' => [bot_comment(good_comment(environment, head_sha: v(:before)))],
      'no bot comment' => [],
      'two marker comments' => [bot_comment(good), bot_comment(good, comment_id: 1002)],
      'another author' => [bot_comment(good, login: 'octocat')],
      'a section with no plan' => [bot_comment(plan_comment_text(**no_plan))],
      'two digest lines' => [bot_comment(good_comment(environment, digests: [digest_for(environment), other]))],
      'a malformed digest' => [bot_comment(good_comment(environment, digests: ['F' * 63]))] }
  end

  it 'fails, naming no digest and printing no comment text, on any other comment, and runs no apply',
     requirement: 'the-merge-plan-digest-must-equal-the-digest-the-pull-request-was-reviewed-with',
     scenario: 'a-mismatch-or-a-missing-piece-fails' do
    keys = %i[gate policy policy_result digest apply]
    environments.each do |environment|
      digests = environments.flat_map { |name| [digest_for(name), digest_for(name, 'other')] }
      fakes = digest_fakes(environment)
      variants = digest_variants(environment).transform_values { |comments| comments_setup(comments) }
      variants['a failing gh'] = ->(dirs) { gh_failure(dirs, 'issues/42/comments') }
      variants.each do |name, setup|
        result = chain(environment, *keys, setup: setup, fakes: fakes)

        expect_stopped_at(result, environment, :digest, name)
        expect(leaked(result[:output], digests, ApplyGithubData::COMMENT_MARKER, gh_marker)).to eq([]),
               "#{environment}, #{name}: the output holds a digest or comment text"
      end
    end
  end
end
