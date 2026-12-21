# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red test for the plan-policies change (capability: terraform-stack), tasks.md
# 1.5: the CI job named "Terraform" installs conftest, with bin/install-conftest,
# before it runs bin/tf-check and before it runs the Terraform-tagged specs, and
# keeps its read-only, no-AWS shape.
RSpec.describe 'CI Terraform job installs conftest' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:ci_path) { File.join(repo_root, '.github', 'workflows', 'ci.yml') }
  let(:ci) { YAML.safe_load_file(ci_path, aliases: true) }
  let(:job_key) { ci.fetch('jobs').find { |_key, job| job['name'] == 'Terraform' }&.first }

  def job
    expect(job_key).not_to be_nil, 'ci.yml has no job named "Terraform"'
    ci.fetch('jobs').fetch(job_key)
  end

  def steps = job.fetch('steps', [])

  # The job's lines in ci.yml, for the version comments YAML drops.
  def job_lines
    lines = File.readlines(ci_path, chomp: true)
    start = lines.index("  #{job_key}:")
    finish = ((start + 1)...lines.size).find { |i| lines[i].match?(/\A  [A-Za-z0-9_-]+:/) } || lines.size
    lines[start...finish]
  end

  def index_of_run(pattern) = steps.index { |step| step['run'].to_s.match?(pattern) }

  it 'runs bin/install-conftest before bin/tf-check and before rspec --tag terraform, and keeps the job read-only',
     requirement: 'bin-tf-check-verifies-the-plan-policies',
     scenario: 'the-ci-job-installs-conftest-before-it-runs-the-checks-and-the-tagged-specs' do
    install = steps.index { |step| step['name'] == 'Install conftest' }
    expect(install).not_to be_nil, 'the Terraform job has no step named "Install conftest"'
    expect(steps[install]['run'].to_s.strip).to eq('bin/install-conftest')
    expect(steps[install].keys - %w[name run]).to eq([]), 'the install step has a uses, env or other key'
    expect(steps[install]['run']).not_to include('${{')

    checks = index_of_run(%r{^\s*bin/tf-check\b})
    tagged = index_of_run(/rspec --tag terraform/)
    expect(checks).not_to be_nil, 'no step runs bin/tf-check'
    expect(tagged).not_to be_nil, 'no step runs rspec --tag terraform'
    expect(install).to be < checks
    expect(install).to be < tagged

    expect(job['permissions']).to eq('contents' => 'read')
    expect(job).not_to have_key('environment')
    forbidden = /secrets\.|id-token|AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY|role-to-assume/
    expect(job_lines.join("\n")).not_to match(forbidden)
    expect(steps.map { |step| step['uses'].to_s }).not_to include(a_string_starting_with('aws-actions/'))
    uses = job_lines.grep(/^\s*-?\s*uses:/)
    unpinned = uses.grep_v(%r{uses:\s*[\w.-]+/[\w./-]+@[0-9a-f]{40}\s+#\s*v\d})
    expect(unpinned).to eq([]), "actions not pinned to a commit with a version comment: #{unpinned.map(&:strip)}"
  end
end
