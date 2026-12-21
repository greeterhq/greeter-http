# frozen_string_literal: true

require 'spec_helper'
require 'base64'
require 'json'
require_relative '../support/plan_workflow'
require_relative '../support/plan_step_runner'

# Red tests for the plan-on-pull-request change (capability:
# plan-on-pull-request).
#
# Sealed runs of single steps of .github/workflows/plan.yml: the fork check,
# the relevance check, the plan role check, the lock file check, the output
# read, the plan, the approval lookup and the gate of the stage job, and the
# comment step of the comment job (design.md D7, D8, D9, S1 to S8). See
# spec/support/plan_step_runner.rb for how a step runs. Nothing reaches AWS or
# GitHub.
RSpec.describe 'Plan workflow steps' do
  include PlanWorkflow
  include PlanWorkflow::Steps
  include PlanStepRunner

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:marker) { 'PLAN-VALUE-MARKER-5T9' }
  let(:label) { 'allow-stateful-destroy' }
  let(:bot_comment) do
    { 'id' => 101, 'user' => { 'login' => 'github-actions[bot]' }, 'body' => "#{PlanWorkflow::MARKER}\nold plan" }
  end
  let(:foreign_comment) do
    { 'id' => 7, 'user' => { 'login' => 'octocat' }, 'body' => "#{PlanWorkflow::MARKER}\nnot ours" }
  end

  RELEVANT_CHANGES = ['infra/terraform/greeter-http/main.tf', 'bin/tf-plan-check', 'bin/package-lambda',
                      '.github/workflows/plan.yml', 'docs/slos.yaml'].freeze
  STAGE_REPORT = "plan-check: import 0, add 0, change 0, destroy 0\nplan-digest: #{'1' * 64}".freeze
  PROD_REPORT = "plan-check: import 0, add 1, change 0, destroy 0\nmodule.observability.aws_sns_topic.paging: " \
                "create\nplan-digest: #{'2' * 64}".freeze
  ROLES = { 'admin' => 'admin', 'maintain' => 'write', 'write' => 'write', 'triage' => 'read', 'read' => 'read',
            'none' => 'none' }.freeze

  def files_answer(*entries)
    entries.map { |entry| entry.is_a?(Hash) ? entry : { 'filename' => entry, 'status' => 'modified' } }
  end

  def relevance_run(answer, values: {})
    steps = plan_steps
    run_step(steps[relevance_index(steps)], values: values,
                                            setup: ->(dir) { gh_answer(dir, 'pulls/42/files', answer) })
  end

  def later_guards(steps, index) = steps.drop(index + 1).map { |step| condition(step['if']) }

  def lock_files(base, head)
    lambda do |dir|
      { PlanWorkflow::SERVICE_ROOT => base, PlanWorkflow::PR_ROOT => head }.each do |root, text|
        next if text.nil?

        FileUtils.mkdir_p(File.join(dir, root))
        File.write(File.join(dir, root, '.terraform.lock.hcl'), text)
      end
    end
  end

  def labeled(login, name = label, event = 'labeled')
    { 'event' => event, 'label' => { 'name' => name }, 'actor' => login && { 'login' => login } }
  end

  def approval_answers(labels: [label], events: [labeled('octo-admin')], roles: { 'octo-admin' => 'admin' })
    lambda do |dir|
      gh_answer(dir, 'issues/42/labels', labels.map { |name| { 'name' => name } })
      gh_answer(dir, 'issues/42/events', events)
      roles.each do |login, role|
        gh_answer(dir, "collaborators/#{login}/permission", { 'permission' => ROLES.fetch(role), 'role_name' => role })
      end
    end
  end

  def approval_run(setup, values: {})
    steps = plan_steps
    run_step(steps[approval_index(steps)], setup: setup, values: values)
  end

  def approved(result) = outputs(result[:github_output])['approved']

  def gate_run(report, blocked: '', exit_code: '0', values: {}, setup: nil)
    steps = plan_steps
    fakes = { 'FAKE_REPORT' => report, 'FAKE_BLOCKED' => blocked, 'FAKE_GATE_EXIT' => exit_code }
    run_step(steps[gate_index(steps)], values: values, fakes: fakes, setup: setup)
  end

  def plan_run(exit_code)
    steps = plan_steps
    run_step(steps[plan_index(steps)], fakes: { 'FAKE_PLAN_EXIT' => exit_code, 'FAKE_MARKER' => marker })
  end

  # The ::stop-commands:: token of a log and the text it encloses.
  def stop_commands(output)
    token = output[/^::stop-commands::(\S+)$/, 1]
    return [nil, nil] unless token

    [token, output[/^::stop-commands::#{Regexp.escape(token)}\n(.*?)^::#{Regexp.escape(token)}::$/m, 1]]
  end

  def comment_step
    step = steps_of(comment_job).find { |candidate| candidate['run'].to_s.include?('comments') }
    expect(step).not_to be_nil, 'the comment job has no step that writes the comment'
    step
  end

  def comment_values(stage: STAGE_REPORT, prod: PROD_REPORT, **rest)
    { stage_report: Base64.strict_encode64(stage), prod_report: Base64.strict_encode64(prod), **rest }
  end

  def comment_answers(head_sha: PlanStepRunner::HEAD_SHA, comments: [])
    lambda do |dir|
      gh_answer(dir, 'pulls/42', { 'head' => { 'sha' => head_sha } })
      gh_answer(dir, 'issues/42/comments', comments)
    end
  end

  def comment_run(values: comment_values, setup: comment_answers) = run_step(comment_step, values: values, setup: setup)

  # The body of the comment the step wrote, from -f body=... or a JSON --input.
  def sent_body(result)
    text = result[:gh_body]
    parsed = begin
      JSON.parse(text)
    rescue JSON::ParserError
      nil
    end
    return parsed['body'].to_s if parsed.is_a?(Hash)

    text[/^body=(.*)\z/m, 1] || text
  end

  def section(body, heading)
    start = body.index("### #{heading}")
    expect(start).not_to be_nil, "the comment has no heading ### #{heading}"
    rest = body[(start + 1)..]
    body[start, (rest.index("\n### ") || rest.length) + 1]
  end

  describe 'requirement: the workflow plans pull requests that change the Terraform root' do
    it 'writes fork=true and a notice for a fork, and every later step requires fork != true',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'a-pull-request-from-a-fork-plans-nothing' do
      steps = plan_steps
      index = fork_index(steps)
      expect(index).to eq(0), 'the fork check is not the first step'
      id = steps[index]['id']
      expect(id).not_to be_nil, 'the fork check has no id'

      ['someone/greeter-http', '', 'GreeterHQ/Greeter-HTTP'].each do |head|
        result = run_step(steps[index], values: { head_repo: head })
        expect(result[:exit]).to eq(0), "head #{head.inspect}: #{result[:output]}"
        expect(outputs(result[:github_output])['fork']).to eq('true'), "head #{head.inspect}"
        expect(result[:summary]).to match(/fork/i), "head #{head.inspect}: no notice"
      end
      unguarded = later_guards(steps, index).reject { |guard| guard.include?("steps.#{id}.outputs.fork != 'true'") }
      expect(unguarded).to eq([])
    end

    it 'writes fork=false and no notice for a pull request from this repository',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'a-pull-request-from-this-repository-is-planned' do
      steps = plan_steps
      index = fork_index(steps)
      result = run_step(steps[index])

      expect(result[:exit]).to eq(0), result[:output]
      expect(outputs(result[:github_output])['fork']).to eq('false')
      expect(result[:summary]).to eq('')
      expect(relevance_index(steps)).to eq(index + 1)
    end

    it 'writes relevant=false and a notice when no relevant file changed, and true for each relevant file',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'only-a-change-to-a-relevant-file-is-planned' do
      steps = plan_steps
      index = relevance_index(steps)
      id = steps[index]['id']
      expect(id).not_to be_nil, 'the relevance check has no id'

      none = relevance_run(files_answer('README.md', 'lib/greeter_http/app.rb'))
      expect(none[:exit]).to eq(0), none[:output]
      expect(outputs(none[:github_output])['relevant']).to eq('false')
      expect(none[:summary]).to match(/no relevant file/i)
      expect(none[:gh_calls]).to include('GET pulls/42/files')
      unguarded = later_guards(steps, index).reject { |guard| guard.include?("steps.#{id}.outputs.relevant == 'true'") }
      expect(unguarded).to eq([])

      RELEVANT_CHANGES.each do |file|
        renamed = { 'filename' => 'docs/renamed.txt', 'status' => 'renamed', 'previous_filename' => file }
        [files_answer('README.md', file), files_answer(renamed)].each do |answer|
          result = relevance_run(answer)
          expect(outputs(result[:github_output])['relevant']).to eq('true'), "#{file}: #{result[:output]}"
          expect(result[:summary]).to eq(''), "#{file}: a notice was written"
        end
      end
    end

    it 'counts a failed, malformed or capped change lookup as relevant, with one fixed line',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'a-failed-change-lookup-counts-as-relevant' do
      steps = plan_steps
      step = steps[relevance_index(steps)]
      many = files_answer(*Array.new(3000) { |i| "docs/file-#{i}.md" })
      cases = {
        'a failed call' => [->(dir) { gh_failure(dir, 'pulls/42/files') }, {}],
        'an answer that is not a list' => [->(dir) { gh_answer(dir, 'pulls/42/files', { 'message' => 'x' }) }, {}],
        'text that is not JSON' => [->(dir) { gh_answer(dir, 'pulls/42/files', 'not json') }, {}],
        '3000 files' => [->(dir) { gh_answer(dir, 'pulls/42/files', many) }, {}],
        'a number that is not digits' => [->(dir) { gh_answer(dir, 'pulls/42/files', files_answer('README.md')) },
                                          { number: '42;id' }]
      }

      cases.each do |name, (setup, values)|
        result = run_step(step, values: values, setup: setup)
        expect(result[:exit]).to eq(0), "#{name}: #{result[:output]}"
        expect(outputs(result[:github_output])['relevant']).to eq('true'), name
        expect(summary_lines(result).size).to eq(1), "#{name}: #{result[:summary]}"
        expect(result[:summary]).to match(/lookup failed/i), name
        expect(result[:log]).not_to include('42;id'), "#{name}: gh was called with a bad number"
      end
    end

    it 'fails with the fixed error, after the relevance check and before credentials, when the ARN is empty',
       requirement: 'the-workflow-plans-pull-requests-that-change-the-terraform-root',
       scenario: 'a-missing-plan-role-arn-fails-before-credentials' do
      steps = plan_steps
      index = role_check_index(steps)
      expect(index).to be > relevance_index(steps)
      expect(index).to be < credentials_index(steps)

      empty = run_step(steps[index], values: { role_arn: '' })
      expect(empty[:exit]).to eq(1)
      expect(empty[:output].lines.map(&:chomp))
        .to include('::error::the repository variable AWS_PLAN_ROLE_ARN is not set')
      set = run_step(steps[index])
      expect(set[:exit]).to eq(0), set[:output]
    end
  end

  describe 'requirement: each environment is planned at the pull request head with the deployed release' do
    it 'stops before credentials when the head lock file differs from the base one or is missing',
       requirement: 'each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release',
       scenario: 'a-changed-lock-file-stops-the-plan-before-credentials' do
      steps = plan_steps
      index = lock_check_index(steps)
      expect(index).to be < credentials_index(steps)

      same = run_step(steps[index], setup: lock_files('LOCK-SAME-2C6', 'LOCK-SAME-2C6'))
      expect(same[:exit]).to eq(0), same[:output]
      { 'a changed lock file' => %w[LOCK-BASE-3M1 LOCK-HEAD-8V4], 'no head lock file' => ['LOCK-BASE-3M1', nil],
        'no base lock file' => [nil, 'LOCK-HEAD-8V4'] }.each do |name, (base, head)|
        result = run_step(steps[index], setup: lock_files(base, head))
        expect(result[:exit]).to eq(1), "#{name}: #{result[:output]}"
        expect(result[:output]).to include('::error::'), name
        expect(result[:output]).not_to include('LOCK-BASE-3M1', 'LOCK-HEAD-8V4')
      end
    end

    it 'refuses a malformed release tag or root_ref without echoing it, before packaging',
       requirement: 'each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release',
       scenario: 'values-from-state-are-checked-before-use' do
      steps = plan_steps
      index = outputs_index(steps)
      expect(index).to be < package_index(steps)
      good = { 'FAKE_RELEASE_TAG' => PlanStepRunner::RELEASE_TAG, 'FAKE_ROOT_REF' => PlanStepRunner::ROOT_REF }

      ok = run_step(steps[index], fakes: good)
      expect(ok[:exit]).to eq(0), ok[:output]
      expect(outputs(ok[:github_output])).to include('release_tag' => PlanStepRunner::RELEASE_TAG,
                                                     'root_ref' => PlanStepRunner::ROOT_REF)
      bad = { 'a tag without the v' => { 'FAKE_RELEASE_TAG' => '0.5.35' },
              'a two-part tag' => { 'FAKE_RELEASE_TAG' => 'v0.5' },
              'a tag with a suffix' => { 'FAKE_RELEASE_TAG' => 'v0.5.35-rc1' },
              'a short root_ref' => { 'FAKE_ROOT_REF' => '0123456' },
              'an upper-case root_ref' => { 'FAKE_ROOT_REF' => PlanStepRunner::ROOT_REF.upcase } }
      bad.each do |name, fakes|
        result = run_step(steps[index], fakes: good.merge(fakes))
        expect(result[:exit]).to eq(1), "#{name} was accepted"
        expect(result[:output]).to include('::error::'), name
        expect(result[:output]).not_to include(fakes.values.first), "#{name}: the message echoes the value"
        expect(outputs(result[:github_output]).keys).not_to include('release_tag', 'root_ref')
      end
    end

    it 'plans pr/ with -lock=false, the release zip and the state values, and never applies',
       requirement: 'each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release',
       scenario: 'the-plan-is-read-only-and-uses-the-deployed-code' do
      result = plan_run('0')
      expect(result[:exit]).to eq(0), result[:output]

      call = result[:log].lines.find { |line| line.match?(/\bplan\b/) && line.include?("-chdir=#{PlanWorkflow::PR_ROOT}") }
      expect(call).not_to be_nil, "no terraform -chdir=#{PlanWorkflow::PR_ROOT} plan call: #{result[:log]}"
      expect(call).to include('-lock=false', '-input=false', '-no-color', '-var-file=stage.tfvars',
                              "lambda_zip=#{result[:dir]}/tmp/lambda-release.zip",
                              "release_tag=#{PlanStepRunner::RELEASE_TAG}", "root_ref=#{PlanStepRunner::ROOT_REF}")
      expect(call).to match(%r{-out[= ]#{Regexp.escape(result[:dir])}/tmp/})
      expect(run_bodies.grep(/\bterraform\b[^\n]*\b(?:apply|import|state)\b/)).to eq([])
    end
  end

  describe 'requirement: a stateful destroy fails unless an admin or maintainer approved it' do
    it 'approves when the label is on and its last adder is an admin or a maintainer',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'approval-needs-the-label-and-an-admin-or-maintainer' do
      %w[admin maintain].each do |role|
        result = approval_run(approval_answers(roles: { 'octo-admin' => role }))
        expect(result[:exit]).to eq(0), "#{role}: #{result[:output]}"
        expect(approved(result)).to eq('true'), role
        expect(result[:gh_calls]).to include('GET issues/42/labels', 'GET collaborators/octo-admin/permission')
        expect(result[:gh_calls]).to match(%r{^GET issues/42/events$})
      end
      %w[write triage read none].each do |role|
        expect(approved(approval_run(approval_answers(roles: { 'octo-admin' => role })))).to eq('false'), role
      end
      expect(approved(approval_run(approval_answers(labels: ['other-label'])))).to eq('false')
    end

    it 'counts only the actor of the last labeled event for the label',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'the-actor-who-last-added-the-label-counts' do
      roles = { 'octo-admin' => 'admin', 'octo-writer' => 'write' }
      runs = {
        'false' => [labeled('octo-admin'), labeled('octo-admin', label, 'unlabeled'), labeled('octo-writer')],
        'true' => [labeled('octo-writer'), labeled('octo-writer', label, 'unlabeled'), labeled('octo-admin')]
      }

      runs.each do |expected, events|
        expect(approved(approval_run(approval_answers(events: events, roles: roles)))).to eq(expected)
      end
      other = [labeled('octo-writer'), labeled('octo-admin', 'other-label')]
      expect(approved(approval_run(approval_answers(events: other, roles: roles)))).to eq('false')
    end

    it 'writes approved=false and one fixed line for every failed lookup, and exits 0',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'a-failed-lookup-is-no-approval' do
      fail_at = lambda do |path|
        lambda do |dir|
          approval_answers.call(dir)
          gh_failure(dir, path)
        end
      end
      cases = {
        'the label list fails' => [fail_at.call('issues/42/labels'), {}],
        'the events call fails' => [fail_at.call('issues/42/events'), {}],
        'no labeled event' => [approval_answers(events: [labeled('octo-admin', 'other-label')]), {}],
        'a null actor' => [approval_answers(events: [labeled(nil)]), {}],
        'an actor that does not match' => [
          approval_answers(events: [labeled('bad;name')], roles: { 'bad;name' => 'admin' }), {}
        ],
        'a 404 permission' => [approval_answers(roles: {}), {}],
        'a number that is not digits' => [approval_answers, { number: '42;id' }]
      }

      cases.each do |name, (setup, values)|
        result = approval_run(setup, values: values)
        expect(result[:exit]).to eq(0), "#{name}: #{result[:output]}"
        expect(approved(result)).to eq('false'), name
        expect(summary_lines(result).size).to eq(1), "#{name}: #{result[:summary]}"
        expect(result[:summary]).not_to include('octo-admin', 'bad;name')
        expect(result[:log]).not_to include('collaborators/bad', '42;id')
      end
    end

    it 'passes --allow-stateful-destroy to the gate only when APPROVED is exactly true',
       requirement: 'a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it',
       scenario: 'the-gate-gets-the-flag-only-from-the-approval-step' do
      steps = plan_steps
      approval_id = steps[approval_index(steps)]['id']
      expect(approval_id).not_to be_nil, 'the approval step has no id'
      expected_env = /\A\$\{\{\s*steps\.#{Regexp.escape(approval_id)}\.outputs\.approved\s*\}\}\z/
      expect(steps[gate_index(steps)].dig('env', 'APPROVED').to_s).to match(expected_env)

      policy = ->(dir) { File.write(File.join(dir, 'tmp', 'policy-stage.txt'), "policy: pass\n") }
      { 'true' => true, 'false' => false, '' => false }.each do |value, flag|
        call = gate_run(STAGE_REPORT, values: { approved: value }, setup: policy)[:log].lines.find do |line|
          line.start_with?('tf-plan-check ')
        end
        expect(call).not_to be_nil, "APPROVED=#{value.inspect}: the gate did not run"
        expect(call.include?('--allow-stateful-destroy')).to be(flag), "APPROVED=#{value.inspect}"
      end
      expect(run_bodies.grep(/\$\{\{/)).to eq([])
    end
  end

  describe 'requirement: plan output goes only to a file' do
    it 'writes both plan streams and the plan JSON to tmp/ and logs neither',
       requirement: 'plan-output-goes-only-to-a-file',
       scenario: 'plan-output-is-written-to-files-on-the-runner' do
      result = plan_run('0')

      expect(result[:exit]).to eq(0), result[:output]
      expect(result[:plan_text]).to include("stdout-#{marker}", "stderr-#{marker}")
      expect(result[:plan_json]).to include('"resource_changes"')
      expect(result[:log]).to match(/\bshow -json\b/)
      expect(result[:output]).not_to include(marker)
      expect(result[:summary]).not_to include(marker)
    end

    it 'logs only the Error lines, cut and inside a stop-commands block, then a fixed error',
       requirement: 'plan-output-goes-only-to-a-file',
       scenario: 'a-failed-plan-logs-only-error-lines' do
      first = plan_run('1')
      second = plan_run('1')
      expect(first[:exit]).not_to eq(0)

      token, block = stop_commands(first[:output])
      expect(block).not_to be_nil, "no ::stop-commands:: block: #{first[:output]}"
      expect(block).to include('Error: something failed')
      headline = block.lines.find { |line| line.start_with?('│ Error:') }
      expect(headline).not_to be_nil, 'the │ Error: line is missing'
      expect(headline.chomp.length).to be <= 300
      expect(first[:output]).not_to include(marker, 'detail-')
      expect(first[:output].split("::#{token}::", 2).last).to match(/^::error::/)
      expect(stop_commands(second[:output]).first).not_to eq(token)
    end

    it 'puts only the gate report and the blocked lines, each in a safe fence, in the summary',
       requirement: 'plan-output-goes-only-to-a-file',
       scenario: 'the-summary-shows-only-the-gate-report' do
      report = "plan-check: import 0, add 0, change 1, destroy 0\n````\nplan-digest: #{'a' * 64}"
      blocked = 'module.counter.aws_dynamodb_table.this: delete of aws_dynamodb_table needs the label ' \
                'allow-stateful-destroy'
      setup = lambda do |dir|
        File.write(File.join(dir, 'tmp', 'plan-stage.txt'), marker)
        File.write(File.join(dir, 'tmp', 'policy-stage.txt'), "policy: pass\n")
      end
      result = gate_run(report, blocked: blocked, exit_code: '1', setup: setup)

      expect(result[:exit]).to eq(1)
      expect(result[:summary]).to match(/^#+ .*stage/i)
      blocks = fenced_blocks(result[:summary])
      with_policy = "#{report}\npolicy: pass"
      shown = blocks.find { |fence, body| body.chomp.end_with?(with_policy) && safe_fence?(fence, body) }
      expect(shown).not_to be_nil, result[:summary]
      expect(blocks.find { |fence, body| body.include?(blocked) && safe_fence?(fence, body) }).not_to be_nil
      expect(result[:summary]).not_to include(marker)
      expect(result[:output]).not_to include('plan-check:', 'plan-digest:', blocked, 'policy:')
    end
  end

  describe 'requirement: one comment per pull request is written by a job with no AWS access' do
    it 'writes the report as one line of base64 and nothing else from it to GITHUB_OUTPUT',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'the-report-reaches-the-comment-job-as-one-base64-line' do
      report = ['plan-check: import 0, add 0, change 0, destroy 0', 'EOF', 'ghadelimiter_0123',
                '::set-output name=planned::false', '::add-mask::abc', "plan-digest: #{'0' * 64}"].join("\n")
      policy = ->(dir) { File.write(File.join(dir, 'tmp', 'policy-stage.txt'), "policy: pass\n") }
      lines = gate_run(report, setup: policy)[:github_output].lines.map(&:chomp).reject(&:empty?)
      encoded = lines.grep(/\Areport=/)

      expect(encoded.size).to eq(1), lines.join("\n")
      value = encoded.first.delete_prefix('report=')
      expect(value).to match(%r{\A[A-Za-z0-9+/]+=*\z})
      expect(Base64.strict_decode64(value).force_encoding('UTF-8').chomp).to eq("#{report}\npolicy: pass")
      expect(lines - encoded).to all(match(/\A[a-z_]+=\S*\z/))
      long = gate_run('x' * 70_000, setup: policy)[:github_output][/^report=(\S+)$/, 1]
      expect(Base64.strict_decode64(long.to_s).length).to be_between(1, 30_000)
      expect(steps_of(comment_job).filter_map { |step| step['run'] }.join).to match(/base64\s+(?:-d|-D|--decode)\b/)
    end

    it 'writes no comment when the pull request head is no longer the planned commit',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'a-stale-run-does-not-overwrite-a-newer-comment' do
      stale = comment_run(setup: comment_answers(head_sha: 'f' * 40))
      expect(stale[:exit]).to eq(0), stale[:output]
      expect(gh_writes(stale)).to eq([])
      expect(summary_lines(stale).size).to eq(1)

      fresh = comment_run
      expect(fresh[:exit]).to eq(0), fresh[:output]
      expect(gh_writes(fresh)).not_to be_empty
    end

    it 'updates the bot comment with the marker in place and never creates a second one',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'the-comment-is-found-by-its-marker-and-updated-in-place' do
      runs = { [foreign_comment, bot_comment] => ['PATCH issues/comments/101'],
               [] => ['POST issues/42/comments'],
               [foreign_comment] => ['POST issues/42/comments'] }
      runs.each do |comments, expected|
        result = comment_run(setup: comment_answers(comments: comments))
        expect(result[:exit]).to eq(0), result[:output]
        expect(gh_writes(result)).to eq(expected), comments.map { |comment| comment['id'] }.inspect
      end

      bad_id = comment_run(setup: comment_answers(comments: [bot_comment.merge('id' => '101;x')]))
      expect(bad_id[:log]).not_to include('101;x')
      bad_number = comment_run(values: comment_values(number: '42;id'))
      expect(bad_number[:log]).not_to include('42;id')
    end

    it 'builds the marker, the planned commit and one fenced section per environment',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'the-comment-has-a-section-per-environment' do
      body = sent_body(comment_run)
      lines = body.lines.map(&:chomp)

      expect(lines.first).to eq(PlanWorkflow::MARKER)
      expect(lines[1]).to include(PlanStepRunner::HEAD_SHA)
      expect(body.index('### Terraform plan (stage)').to_i).to be < body.index('### Terraform plan (prod)').to_i
      { PlanWorkflow::STAGE_NAME => STAGE_REPORT, PlanWorkflow::PROD_NAME => PROD_REPORT }.each do |heading, report|
        part = section(body, heading)
        expect(fenced_blocks(part).find { |_fence, text| text.include?(report) }).not_to be_nil, heading
      end

      failed = sent_body(comment_run(values: comment_values(prod: '', prod_result: 'failure')))
      expect(section(failed, PlanWorkflow::PROD_NAME)).to include('The plan failed. See the workflow run.')
    end

    # Each report is just over 30000 characters, so each base64 env value stays
    # well under Linux's 128 KiB limit for one string (E2BIG).
    it 'fences a hostile report safely, cuts each report at 30000 characters and keeps the body within 65536',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'the-report-cannot-break-out-of-its-fence' do
      hostile = ['@octocat ```', '`````', '<!-- hidden -->', 'module.a.aws_b.c: update name',
                 *Array.new(1200) { |i| "line #{i} of a long report" }].join("\n")
      expect(hostile.length).to be_between(30_001, 32_000)
      body = sent_body(comment_run(values: comment_values(stage: hostile, prod: hostile)))

      blocks = fenced_blocks(body).select { |_fence, inner| inner.include?('@octocat') }
      expect(blocks.size).to eq(2), body[0, 500]
      blocks.each do |fence, text|
        expect(safe_fence?(fence, text)).to be(true)
        expect(text.chomp.length).to eq(30_000)
      end
      expect(body.lines.map(&:strip).count('Report truncated.')).to eq(2)
      expect(body.length).to be <= 65_536
      outside = fenced_blocks(body).reduce(body) { |rest, (_f, inner)| rest.sub(inner, '') }
      expect(outside).not_to include('@octocat')
      expect(outside.scan('<!--').size).to eq(1)
    end

    it 'updates an existing comment to say no plan ran, and creates none, when neither job planned',
       requirement: 'one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access',
       scenario: 'nothing-is-written-when-no-plan-ran' do
      neither = comment_values(stage: '', prod: '', stage_planned: 'false', prod_planned: 'false')

      patched = comment_run(values: neither, setup: comment_answers(comments: [bot_comment]))
      expect(patched[:exit]).to eq(0), patched[:output]
      expect(gh_writes(patched)).to eq(['PATCH issues/comments/101'])
      expect(sent_body(patched).strip).to eq("#{PlanWorkflow::MARKER}\nNo relevant file changed at " \
                                             "#{PlanStepRunner::HEAD_SHA}. No plan ran.")
      stale = comment_run(values: neither, setup: comment_answers(head_sha: 'f' * 40, comments: [bot_comment]))
      expect(gh_writes(stale)).to eq([])
      expect(summary_lines(stale)).not_to be_empty
      none = comment_run(values: neither, setup: comment_answers(comments: []))
      expect([none[:exit], gh_writes(none)]).to eq([0, []])
      expect(summary_lines(none).size).to eq(1)
      expect(none[:summary]).to match(/no plan ran/i)

      one = sent_body(comment_run(values: comment_values(prod: '', prod_planned: 'false')))
      expect(section(one, PlanWorkflow::PROD_NAME)).to include('No relevant file changed. No plan ran.')
    end
  end
end
