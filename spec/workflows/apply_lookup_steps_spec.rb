# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/apply_workflow_reader'
require_relative '../support/apply_step_runner'
require_relative '../support/apply_github_data'
require_relative '../support/apply_output_checks'

# Red tests for the apply-on-merge change (capability: apply-on-merge,
# tasks.md 1.2).
#
# Runs the pull request lookup step and the tree step of each apply job sealed
# (design.md D3, D4, S2, S3, S6), once for stage and once for prod inside each
# example, with the stubs of spec/fixtures/apply. `sleep` is a stub that
# returns at once. A step that is missing fails the example with a message.
RSpec.describe 'Apply lookup steps' do
  include ApplyWorkflowReader
  include ApplyStepRunner
  include ApplyGithubData
  include ApplyOutputChecks

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:tree) { 'c' * 40 }
  let(:other_tree) { 'd' * 40 }

  def lookup(environment, **options) = run_apply_steps(environment, [apply_step(environment, :lookup)], **options)

  def tree_run(environment, merge_tree: tree, head_tree: tree, edit: nil)
    setup = lambda do |dirs|
      gh_trees(dirs, merge_tree: merge_tree, head_tree: head_tree)
      edit&.call(dirs[:workspace])
    end
    run_apply_steps(environment, [apply_step(environment, :tree)], setup: setup)
  end

  def lookups(result) = gh_calls_to(result, "commits/#{v(:merge_sha)}/pulls")

  def expect_before_credentials(environment, key)
    expect(apply_step_index(environment, key)).to be < credentials_index(environment)
  end

  # The checks of a lookup that must stop the job before any credentials.
  def expect_lookup_refused(result, environment, label)
    where = "#{environment}, #{label}"
    expect(result[:exit]).to eq(1), "#{where}: exit #{result[:exit]}\n#{result[:output]}"
    expect(error_line?(result[:output])).to be(true), "#{where}: no ::error:: line"
    expect(result[:github_output]).to eq(''), "#{where}: wrote to GITHUB_OUTPUT"
    expect(leaked(result[:output], gh_marker)).to eq([]), "#{where}: printed gh's error text"
    expect_before_credentials(environment, :lookup)
  end

  it 'continues with exactly one merged pull request into main whose merge commit is the pushed commit',
     requirement: 'a-run-applies-only-the-pull-request-that-merged-its-commit-on-the-first-attempt',
     scenario: 'exactly-one-matching-merged-pull-request-continues' do
    environments.each do |environment|
      others = [pull_request(number: 7, merged: false), pull_request(number: 8, merge_sha: v(:before))]
      now = lookup(environment, setup: ->(dirs) { gh_pull_requests(dirs, [*others, pull_request]) })
      later = lookup(environment, setup: lambda { |dirs|
        gh_pull_requests(dirs, [[], [], [pull_request]], per_lookup: true)
      })

      expect(now[:exit]).to eq(0), "#{environment}: #{now[:output]}"
      expect(outputs_of(now)).to include('42', v(:head_sha))
      expect([lookups(now), sleeps(now)]).to eq([1, 0])
      expect(later[:exit]).to eq(0), "#{environment}, after two empty lookups: #{later[:output]}"
      expect(outputs_of(later)).to include('42', v(:head_sha))
      expect([lookups(later), sleeps(later)]).to eq([3, 2])
    end
  end

  def outputs_of(result)
    result[:github_output].lines.filter_map { |line| line.chomp.split('=', 2).last if line.include?('=') }
  end

  it 'tries five times, ten seconds apart, when no pull request matches, and fails at once on two matches',
     requirement: 'a-run-applies-only-the-pull-request-that-merged-its-commit-on-the-first-attempt',
     scenario: 'no-match-or-more-than-one-fails' do
    environments.each do |environment|
      never = { 'no pull request' => [], 'an open one' => [pull_request(merged: false)],
                'another merge commit' => [pull_request(merge_sha: v(:before))],
                'another base' => [pull_request(base: 'release')] }
      never.each do |label, list|
        result = lookup(environment, setup: ->(dirs) { gh_pull_requests(dirs, list) })
        expect_lookup_refused(result, environment, label)
        expect([lookups(result), sleeps(result)]).to eq([5, 4]), "#{environment}, #{label}"
      end
      failing = lookup(environment, setup: ->(dirs) { gh_failure(dirs, "commits/#{v(:merge_sha)}/pulls") })
      expect_lookup_refused(failing, environment, 'gh always fails')
      expect([lookups(failing), sleeps(failing)]).to eq([5, 4])

      two = lookup(environment, setup: ->(dirs) { gh_pull_requests(dirs, [pull_request, pull_request(number: 43)]) })
      expect_lookup_refused(two, environment, 'two matches')
      expect([lookups(two), sleeps(two)]).to eq([1, 0])
    end
  end

  it 'refuses a re-run before it asks GitHub anything',
     requirement: 'a-run-applies-only-the-pull-request-that-merged-its-commit-on-the-first-attempt',
     scenario: 'a-re-run-applies-nothing' do
    environments.each do |environment|
      result = lookup(environment, values: { attempt: '2' }, setup: ->(dirs) { gh_pull_requests(dirs, [pull_request]) })

      expect_lookup_refused(result, environment, 're-run')
      expect(result[:gh_calls]).to eq(''), "#{environment}: the step called gh on a re-run"
      expect(sleeps(result)).to eq(0)
    end
  end

  it 'continues when the merge tree equals the head tree and both files equal those of the tools checkout',
     requirement: 'the-merged-tree-must-equal-the-pull-request-head-tree-and-keep-the-workflow-and-lock-file',
     scenario: 'equal-trees-continue' do
    environments.each do |environment|
      result = tree_run(environment)

      expect(result[:exit]).to eq(0), "#{environment}: #{result[:output]}"
      expect(gh_calls_to(result, "git/commits/#{v(:merge_sha)}")).to eq(1)
      expect(gh_calls_to(result, "git/commits/#{v(:head_sha)}")).to eq(1)
    end
  end

  it 'fails, naming no tree, when the trees differ, a tree is malformed or gh fails',
     requirement: 'the-merged-tree-must-equal-the-pull-request-head-tree-and-keep-the-workflow-and-lock-file',
     scenario: 'different-or-unreadable-trees-fail' do
    environments.each do |environment|
      runs = { 'different trees' => tree_run(environment, head_tree: other_tree),
               'a malformed tree' => tree_run(environment, merge_tree: 'not-a-tree', head_tree: 'not-a-tree'),
               'a failing gh' => run_apply_steps(environment, [apply_step(environment, :tree)],
                                                 setup: ->(dirs) { gh_failure(dirs, "git/commits/#{v(:head_sha)}") }) }
      runs.each do |label, result|
        expect(result[:exit]).to eq(1), "#{environment}, #{label}: exit #{result[:exit]}\n#{result[:output]}"
        expect(error_line?(result[:output])).to be(true), "#{environment}, #{label}: no ::error:: line"
        expect(leaked(result[:output], tree, other_tree, 'not-a-tree', gh_marker)).to eq([]), "#{environment}, #{label}"
        expect_before_credentials(environment, :tree)
      end
    end
  end

  it 'fails when apply.yml or the lock file differs from, or is missing in, the tools checkout',
     requirement: 'the-merged-tree-must-equal-the-pull-request-head-tree-and-keep-the-workflow-and-lock-file',
     scenario: 'a-changed-workflow-or-lock-file-fails' do
    lock = 'infra/terraform/greeter-http/.terraform.lock.hcl'
    flow = '.github/workflows/apply.yml'
    environments.each do |environment|
      edits = { 'a changed workflow' => lambda { |root|
        File.write(File.join(root, 'merge', flow), "CHANGED-FILE-MARKER\n")
      },
                'a changed lock file' => lambda { |root|
                  File.write(File.join(root, 'merge', lock), "CHANGED-FILE-MARKER\n")
                },
                'no workflow in the merge' => ->(root) { FileUtils.rm_f(File.join(root, 'merge', flow)) },
                'no workflow in the tools checkout' => ->(root) { FileUtils.rm_f(File.join(root, flow)) },
                'no lock file in the merge' => ->(root) { FileUtils.rm_f(File.join(root, 'merge', lock)) },
                'no lock file in the tools checkout' => ->(root) { FileUtils.rm_f(File.join(root, lock)) } }
      edits.each do |label, edit|
        result = tree_run(environment, edit: edit)

        expect(result[:exit]).to eq(1), "#{environment}, #{label}: exit #{result[:exit]}\n#{result[:output]}"
        expect(error_line?(result[:output])).to be(true), "#{environment}, #{label}: no ::error:: line"
        expect(leaked(result[:output], 'CHANGED-FILE-MARKER')).to eq([]), "#{environment}, #{label}"
      end
    end
  end
end
