# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the adopt-terraform change (capability: terraform-stack).
#
# Parses .github/workflows/ci.yml and checks the job named "Terraform"
# (design.md D10): it runs bin/tf-check with no AWS access, and installs its
# tools at exact versions.
RSpec.describe 'CI Terraform job' do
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

  def run_text = steps.filter_map { |step| step['run'] }.join("\n")

  it 'runs bin/tf-check with read-only contents and no AWS credentials, secrets or environment',
     requirement: 'local-terraform-checks-run-without-aws',
     scenario: 'the-ci-job-has-no-aws-access' do
    expect(job['permissions']).to eq('contents' => 'read')
    expect(job).not_to have_key('environment')
    expect(run_text).to match(%r{^\s*bin/tf-check\b})
    expect(steps.map { |step| step['uses'].to_s }).not_to include(a_string_starting_with('aws-actions/'))
    forbidden = /secrets\.|id-token|AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY|role-to-assume/
    expect(job_lines.join("\n")).not_to match(forbidden)

    uses = job_lines.grep(/^\s*-?\s*uses:/)
    expect(uses).not_to be_empty
    unpinned = uses.grep_v(%r{uses:\s*[\w.-]+/[\w./-]+@[0-9a-f]{40}\s+#\s*v\d})
    expect(unpinned).to eq([]), "actions not pinned to a commit with a version comment: #{unpinned.map(&:strip)}"
  end

  it 'pins the tflint ruleset and the Terraform, tflint and checkov versions',
     requirement: 'local-terraform-checks-run-without-aws',
     scenario: 'tool-versions-are-pinned' do
    %w[greeter-http shared].each do |root|
      tflint_hcl = File.join(repo_root, 'infra', 'terraform', root, '.tflint.hcl')
      expect(File.exist?(tflint_hcl)).to be(true), "infra/terraform/#{root}/.tflint.hcl is missing"
      aws_plugin = File.read(tflint_hcl)[/plugin\s+"aws"\s*\{(.*?)\}/m, 1]
      expect(aws_plugin).not_to be_nil, "infra/terraform/#{root}/.tflint.hcl has no aws plugin"
      expect(aws_plugin).to match(/^\s*version\s*=\s*"\d+\.\d+\.\d+"\s*$/)
    end

    inputs = steps.filter_map { |step| step['with'] }
    expect(inputs.filter_map { |with| with['terraform_version'] }).to contain_exactly(match(/\A1\.17\.\d+\z/))
    expect(inputs.filter_map { |with| with['tflint_version'] }).to contain_exactly(match(/\Av?\d+\.\d+\.\d+\z/))
    expect(run_text).to match(/checkov==\d+\.\d+\.\d+/)
  end
end
