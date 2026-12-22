# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/cd_resolve_runner'

# Red tests for the release-safety change (capability: acceptance-gated-release),
# requirement "A release deploys only when its CI run succeeded".
#
# The script of the `resolve` step of cd.yml runs under /bin/bash with a stub
# `gh` and a stub `sleep` (spec/support/cd_resolve_runner.rb), so no example
# waits or reaches the network. The stub answers the list of runs with the
# tab-separated rows the real `gh api --jq` projection prints, so every check
# of the script sees exactly the rows given. The examples at the end carry no
# scenario tag: they are the security checks of design.md (findings 1 to 3).
RSpec.describe 'cd.yml CI check in resolve' do
  include CdResolveRunner

  let(:not_found) { '::error::the CI run of this release was not found' }
  let(:not_succeeded) { '::error::the CI run of this release did not succeed' }
  let(:not_finished) { '::error::the CI run of this release did not finish in 15 minutes' }
  let(:unreadable) { '::error::could not read the CI run of this release' }
  let(:fixed_messages) { [not_found, not_succeeded, not_finished, unreadable] }

  def row(**) = CdResolveRunner.ci_row(**)

  def run(*answers) = CdResolveRunner.run_resolve(answers)

  def stopped(result, message)
    expect(result.exit).to eq(1), "expected exit 1, got #{result.exit}: #{result.output}"
    expect(result.output).to include(message)
    expect(result.github_output).to eq('')
  end

  def written(result)
    expect(result.exit).to eq(0), result.output
    expect(result.github_output).to include("tag=#{CdResolveRunner::TAG}", "sha=#{CdResolveRunner::SHA}")
  end

  it 'lets a release through when its CI run already succeeded, after one query',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-ci-run-that-already-succeeded-lets-the-release-through' do
    result = run([row])

    written(result)
    expect(result.sleeps).to eq([])
    expect(result.run_queries).to eq(1)
  end

  it 'waits for a CI run in progress and passes when it then succeeds',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-ci-run-in-progress-is-waited-for' do
    pending_run = row(status: 'in_progress', conclusion: '-')
    result = run([pending_run], [pending_run], [row])

    written(result)
    expect(result.sleeps).to eq(%w[15 15])
    expect(result.run_queries).to eq(3)
    expect(result.github_output.scan("tag=#{CdResolveRunner::TAG}").size).to eq(1)
    expect(result.github_output.scan("sha=#{CdResolveRunner::SHA}").size).to eq(1)
  end

  it 'stops the release when the CI run failed',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-failed-ci-run-stops-the-release' do
    result = run([row(conclusion: 'failure')])

    expect(result.exit).to eq(1), result.output
    stopped(result, not_succeeded)
  end

  it 'stops the release when the CI run was cancelled',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-cancelled-ci-run-stops-the-release' do
    result = run([row(conclusion: 'cancelled')])

    expect(result.exit).to eq(1), result.output
    stopped(result, not_succeeded)
  end

  it 'stops the release for every conclusion other than the exact word success, without waiting',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'only-the-conclusion-success-lets-the-release-through' do
    ['skipped', 'neutral', 'timed_out', 'action_required', 'stale', 'startup_failure', 'Success', 'success ',
     '-'].each do |conclusion|
      result = run([row(conclusion: conclusion)])

      stopped(result, not_succeeded)
      expect(result.sleeps).to eq([]), "conclusion #{conclusion.inspect} slept"
    end
  end

  it 'ignores rows with too few fields, a non-numeric id or a bad time, and prints none of their text',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-malformed-api-answer-stops-the-release' do
    short = "100\t#{CdResolveRunner::CI_PATH}\tpush\tROWTEXT-short"
    bad_id = row(id: 'ROWTEXT-id')
    bad_time = row(created: 'ROWTEXT-time')
    result = run([short, bad_id, bad_time])

    stopped(result, not_found)
    expect(result.output).not_to include('ROWTEXT')
  end

  it 'stops the release when no run of ci.yml is listed, without waiting',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-release-with-no-ci-run-stops' do
    result = run([])

    stopped(result, not_found)
    expect(result.sleeps).to eq([])
    expect(result.run_queries).to eq(1)
  end

  it 'does not count a run of another commit, branch, event or workflow',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-run-for-another-commit-does-not-count' do
    other_sha = 'f' * 40
    rows = [row(id: 101, sha: other_sha), row(id: 102, branch: 'main'), row(id: 103, event: 'pull_request'),
            row(id: 104, path: '.github/workflows/cd.yml')]
    result = run(rows)

    stopped(result, not_found)
    expect(result.sleeps).to eq([])
  end

  it 'lets the newest matching run decide, in both directions',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'the-newest-matching-run-decides' do
    older = ->(conclusion) { row(id: 100, conclusion: conclusion, created: '2026-12-22T10:00:00Z') }
    newer = ->(conclusion) { row(id: 101, conclusion: conclusion, created: '2026-12-22T11:00:00Z') }

    passing = [run([newer.call('success'), older.call('failure')]), run([older.call('failure'), newer.call('success')])]
    failing = [run([newer.call('failure'), older.call('success')]), run([older.call('success'), newer.call('failure')])]

    expect(passing.map(&:exit)).to eq([0, 0])
    passing.each { |result| written(result) }
    expect(failing.map(&:exit)).to eq([1, 1])
    failing.each { |result| stopped(result, not_succeeded) }
  end

  it 'stops after 60 sleeps of 15 seconds when the CI run never completes',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-ci-run-that-does-not-finish-in-15-minutes-stops-the-release' do
    result = run([row(status: 'in_progress', conclusion: '-')])

    stopped(result, not_finished)
    expect(result.sleeps).to eq(['15'] * 60)
  end

  it 'retries a failed API call after 15 seconds and passes when the next answer succeeds',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'a-failed-api-call-is-retried' do
    result = run(:fail, [row])

    written(result)
    expect(result.sleeps).to eq(['15'])
  end

  it 'stops after 60 sleeps when the API keeps failing, and never prints the API error text',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'an-api-failure-that-lasts-stops-the-release' do
    result = run(:fail)

    stopped(result, unreadable)
    expect(result.sleeps).to eq(['15'] * 60)
    expect(result.output).not_to include(CdResolveRunner::MARKER)
  end

  it 'prints no API text and no workflow command other than its own fixed message',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'api-text-never-reaches-the-log' do
    hostile = row(id: 101, conclusion: '::error::injected')
    hostile_branch = row(id: 102, branch: '::warning::x')
    result = run([hostile, hostile_branch])

    expect(result.exit).to eq(1), result.output
    expect(result.output).not_to include('injected')
    commands = result.output.lines.map(&:chomp).select { |line| line.start_with?('::') }
    expect(commands - fixed_messages).to eq([])
    expect(result.github_output).to eq('')
  end

  it 'gives resolve contents and actions read, a timeout above the wait, and no other job actions',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'the-resolve-job-can-read-runs-and-outlasts-the-wait' do
    jobs = CdResolveRunner.cd_workflow.fetch('jobs')

    expect(jobs.fetch('resolve')['permissions']).to eq({ 'contents' => 'read', 'actions' => 'read' })
    expect(jobs.fetch('resolve')['timeout-minutes'].to_i).to be > 15
    others = jobs.except('resolve').select { |_name, job| (job['permissions'] || {}).key?('actions') }
    expect(others.keys).to eq([])
  end

  it 'queries the runs after the comparison with main and before the write to GITHUB_OUTPUT',
     requirement: 'a-release-deploys-only-when-its-ci-run-succeeded',
     scenario: 'the-ci-check-comes-after-the-commit-checks-and-before-the-outputs' do
    script = CdResolveRunner.resolve_script
    compare_at = script.index('compare/main...')
    query_at = script.index('actions/workflows/ci.yml/runs')
    output_at = script.index('GITHUB_OUTPUT')

    expect(compare_at).not_to be_nil
    expect(query_at).not_to be_nil, 'the resolve script does not query the runs of ci.yml'
    expect(output_at).not_to be_nil
    expect(query_at).to be > compare_at
    expect(query_at).to be < output_at
  end

  # --- Security checks (design.md findings 1 to 3); not OpenSpec scenarios ----

  # Finding 1: no API value reaches a numeric or ordering test before it is
  # checked, so bash prints no "integer expression expected" text.
  it 'ignores a row whose id or time is malformed and prints none of its text' do
    ['1;echo', '0x1', '0', '012', '1234567890123456789'].each do |id|
      result = run([row(id: id)])

      stopped(result, not_found)
      expect(result.output).not_to include('integer expression')
      expect(result.output).not_to include(id)
    end
    result = run([row(created: 'x')])

    stopped(result, not_found)
    expect(result.output).not_to match(/integer expression|unary operator/)
  end

  # The stub ignores the query, so a wrong filter or field order shows only here.
  it 'asks for the push runs of this tag and commit, with the fields in the order the script reads' do
    calls = run([row]).gh_calls
    query = calls.find { |call| call.include?('actions/workflows/ci.yml/runs') }

    expect(query).not_to be_nil, 'the resolve script does not query the runs of ci.yml'
    expect(query).to include("repos/#{CdResolveRunner::REPO}/", 'event=push', "branch=#{CdResolveRunner::TAG}",
                             "head_sha=#{CdResolveRunner::SHA}")
    fields = %w[id path event head_branch head_sha status conclusion created_at]
    order = Regexp.new("#{fields.map { |name| "\\.#{name}\\b" }.join('.*')}.*@tsv", Regexp::MULTILINE)
    expect(calls.join("\n")).to match(order)
  end

  it 'compares ids as numbers when two runs have the same time, and waits for a newer run in progress' do
    tie = run([row(id: 99), row(id: 100, conclusion: 'failure')])
    older = row(id: 100, created: '2026-12-22T10:00:00Z')
    newer = row(id: 101, status: 'in_progress', conclusion: '-', created: '2026-12-22T11:00:00Z')
    waiting = run([older, newer], [older, row(id: 101, conclusion: 'failure', created: '2026-12-22T11:00:00Z')])

    stopped(tie, not_succeeded)
    stopped(waiting, not_succeeded)
    expect(waiting.sleeps).to eq(['15'])
  end

  # Finding 2: an answer that cannot be read is never a pass.
  it 'stops with no output written for a row with three fields and for an empty answer' do
    short = "100\t#{CdResolveRunner::CI_PATH}\tpush"

    results = [run([short]), run([])]

    expect(results.map(&:exit)).to eq([1, 1])
    results.each { |result| stopped(result, not_found) }
  end

  # Finding 3: one step of repository-owned shell holds the token.
  it 'keeps resolve to one step with no uses and the token only in that step env' do
    workflow = CdResolveRunner.cd_workflow
    job = workflow.fetch('jobs').fetch('resolve')
    step = job.fetch('steps').first

    expect(job.fetch('steps').size).to eq(1)
    expect(step).not_to have_key('uses')
    expect(step.fetch('env')).to have_key('GH_TOKEN')
    expect(job['env'].to_h).not_to have_key('GH_TOKEN')
    expect(workflow['env'].to_h).not_to have_key('GH_TOKEN')
  end
end
