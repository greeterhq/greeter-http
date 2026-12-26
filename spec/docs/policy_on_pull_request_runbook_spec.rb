# frozen_string_literal: true

require 'spec_helper'

# Red tests for the policy-on-pull-request change (capability:
# plan-on-pull-request), requirement "The runbook explains a policy denial".
#
# Reads docs/runbooks/adopt-terraform.md as text. The section "Policy on pull
# request" says how to read a denial, how to fix each of the ten rules, and
# that the policies come from the base commit.
RSpec.describe 'policy-on-pull-request runbook' do
  let(:runbook_path) { File.expand_path('../../docs/runbooks/adopt-terraform.md', __dir__) }
  let(:rule_ids) do
    %w[dynamodb-deletion-protection dynamodb-point-in-time-recovery dynamodb-sse-enabled kms-key-rotation
       log-group-retention log-group-kms-key iam-wildcard-resource iam-not-action-or-resource
       iam-admin-managed-policy iam-broad-resource]
  end

  def runbook
    expect(File.exist?(runbook_path)).to be(true), 'docs/runbooks/adopt-terraform.md is missing'
    File.read(runbook_path)
  end

  # The body of the "## <heading>" section, up to the next "## " heading.
  def section(heading)
    body = runbook.split(/^(?=## )/).find { |part| part.start_with?("## #{heading}\n") }
    expect(body).not_to be_nil, "the runbook has no section \"#{heading}\""
    body.to_s
  end

  # The paragraphs and list items of a text.
  def entries(text) = text.split(/\n\s*\n|\n(?=\s*[-*] )|\n(?=\s*\d+\. )/)

  it 'says where a denial appears, its form, that it holds no value and where to find the value',
     requirement: 'the-runbook-explains-a-policy-denial',
     scenario: 'the-section-says-how-to-read-a-denial' do
    expect(runbook.scan(/^## Policy on pull request$/).size).to eq(1), 'the heading does not appear exactly once'
    text = section('Policy on pull request')

    expect(text).to match(/job summary/i)
    expect(text).to match(/plan comment/i)
    expect(text).to include('`policy: <rule-id>: <address>`')
    expect(text).to match(/holds? no (?:attribute )?value|no (?:attribute )?value/i)
    expect(text).to match(/Terraform configuration/i)
    expect(text).to match(/local plan|plan (?:that )?the user runs/i)
  end

  it 'gives each of the ten rule ids one sentence on the fix, and names the allowlist for iam-wildcard-resource',
     requirement: 'the-runbook-explains-a-policy-denial',
     scenario: 'every-rule-has-a-fix' do
    text = section('Policy on pull request')

    rule_ids.each do |id|
      entry = entries(text).find { |candidate| candidate.include?(id) }
      expect(entry).not_to be_nil, "the section does not name #{id}"
      expect(entry.length).to be > id.length + 20, "#{id} has no sentence on the fix"
      expect(rule_ids - [id]).to all(satisfy { |other| !entry.include?(other) }), "#{id} shares its sentence"
    end
    wildcard = entries(text).find { |candidate| candidate.include?('iam-wildcard-resource') }
    expect(wildcard).to include('policy/plan/iam.rego')
    expect(wildcard).to match(/allowlist/i)
  end

  it 'says the policies come from the base commit and what that means for a change to policy',
     requirement: 'the-runbook-explains-a-policy-denial',
     scenario: 'the-section-says-the-policies-come-from-main' do
    text = section('Policy on pull request')

    expect(text).to match(/base commit/i)
    expect(text).to match(/not used for (?:the|its) plan/i)
    expect(text).to match(%r{changes only `policy/`[^.]*runs no plan}i)
    expect(text).to match(/`conftest verify`[^.]*`Terraform` job|`Terraform` job[^.]*`conftest verify`/i)
  end

  it 'holds no email address, secret, token or account id',
     requirement: 'the-runbook-explains-a-policy-denial',
     scenario: 'the-section-holds-no-email-address-secret-or-token' do
    text = section('Policy on pull request')

    expect(text).not_to include('@')
    expect(text).not_to match(/ghp_|github_pat_|AKIA/)
    expect(text).not_to match(/\b\d{12}\b/)
  end

  it 'says policy: error means the check could not run or left no valid result, and keeps the advice',
     requirement: 'the-runbook-explains-a-policy-denial',
     scenario: 'the-section-says-what-policy-error-means' do
    flat = section('Policy on pull request').gsub(/\s*\n\s*/, ' ')
    sentence = flat[/For `policy: error`.*?\.(?=\s|\z)/]

    expect(sentence).not_to be_nil, 'the section has no sentence that starts "For `policy: error`"'
    expect(sentence).to match(/could not run/i)
    expect(sentence).to match(/no valid result/i)
    expect(sentence).to match(/re-run the check once/i)
    expect(sentence).to match(/tell the maintainer of this repository/i)
    expect(flat).not_to include('did not run on the runner')
  end
end
