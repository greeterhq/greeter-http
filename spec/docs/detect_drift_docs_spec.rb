# frozen_string_literal: true

require 'spec_helper'

# Red tests for the detect-drift change (capability: drift-detection).
#
# Reads docs/runbooks/adopt-terraform.md as text. The section "Turn on drift
# detection" gives the user's steps in the order of design.md Migration Plan,
# and its subsection "When drift is reported" says how to respond (design.md
# D6).
RSpec.describe 'detect-drift runbook' do
  let(:runbook_path) { File.expand_path('../../docs/runbooks/adopt-terraform.md', __dir__) }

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

  # The body of the "### <heading>" subsection of a section, up to the next heading.
  def subsection(text, heading)
    body = text.split(/^(?=### )/).find { |part| part.start_with?("### #{heading}\n") }
    expect(body).not_to be_nil, "the section has no subsection \"#{heading}\""
    body.to_s
  end

  # The numbered steps of a text: from "1. " to the next numbered step or heading.
  def steps(text)
    text.split(/^(?=\d+\. |#)/).grep(/\A\d+\. /)
  end

  def turn_on_steps
    steps(section('Turn on drift detection').split(/^### /).first)
  end

  it 'gives the steps to turn on drift detection in order, each with a check and a recovery',
     requirement: 'the-runbook-turns-on-drift-detection',
     scenario: 'the-steps-are-in-order' do
    found = turn_on_steps

    expect(found.size).to eq(7), "expected 7 numbered steps, found #{found.size}"
    merge, plan, apply, protect, release, variable, run = found
    expect(merge).to match(/\bmerge/i)
    expect(plan).to include('bin/tf-plan-check --shared', 'import 0, add 2, change 0, destroy 0', 'tmp/')
    expect(apply).to match(/\bapply\b/)
    expect(protect).to include('aws dynamodb update-table', '--deletion-protection-enabled',
                               'aws dynamodb describe-table', 'Table.DeletionProtectionEnabled', 'True')
    expect(release).to include('v0.5.34', 'import 0, add 0, change 1, destroy 0')
    expect(variable).to include('gh variable set AWS_DRIFT_ROLE_ARN --repo greeterhq/greeter-http', 'drift_role_arn')
    expect(run).to include('gh workflow run drift.yml --repo greeterhq/greeter-http --ref main', 'True')
    expect(run).to match(/no drift/i)
    found.each do |step|
      title = step.lines.first.strip
      expect(step).to match(/^\s*(\*\*)?Check(\*\*)?:/), "step without a Check line: #{title}"
      expect(step).to match(/^\s*(\*\*)?If it fails(\*\*)?:/), "step without an If it fails line: #{title}"
    end
  end

  it 'says how to respond to drift, a failing protection check and a prod roll-back',
     requirement: 'the-runbook-turns-on-drift-detection',
     scenario: 'drift-has-a-response' do
    text = subsection(section('Turn on drift detection'), 'When drift is reported')

    expect(text).to include('Plan:', 'aws dynamodb update-table', '--deletion-protection-enabled', 'drift.yml')
    expect(text).to match(/release/i)
    expect(text).to match(/never[^.]*`?false`?/i)
    expect(text).to match(/never[^.]*local[^.]*apply/i)
    expect(text).to include('Roll back prod', 'module.api.aws_lambda_function.this', 'filename')
    expect(text).to match(/next CD deploy/i)
    expect(text).to match(/any other[^.]*real drift/i)
  end

  # plan-policy-follow-ups: the entry of "When drift is reported" that explains
  # a `policy:` line of the nightly run.
  def policy_entry
    text = subsection(section('Turn on drift detection'), 'When drift is reported')
    entry = text.split(/\n\s*\n|\n(?=[-*] )|\n(?=\d+\. )/).find do |part|
      part.include?('Check the drift plan against the policies')
    end
    expect(entry).not_to be_nil, 'the subsection has no entry for a policy failure'
    entry.gsub(/\s+/, ' ')
  end

  it 'says why a nightly run can fail on a policy before a release, and that this is intended',
     requirement: 'the-runbook-explains-a-policy-failure-of-a-drift-run',
     scenario: 'the-subsection-says-why-a-run-can-fail-before-a-release' do
    entry = policy_entry

    expect(entry).to include('`policy: <rule-id>: <address>`', '`policy: error`')
    expect(entry).to match(/job summary/i)
    expect(entry).to match(/policies come from `main`/i)
    expect(entry).to match(/configuration[^.]*applied release/i)
    expect(entry).to match(/stricter policy[^.]*(?:fail|can fail)[^.]*nightly run[^.]*before the next release/i)
    expect(entry).to match(/intended/i)
  end

  it 'says what to do about a policy line, and what to do about policy: error',
     requirement: 'the-runbook-explains-a-policy-failure-of-a-drift-run',
     scenario: 'the-subsection-says-what-to-do-about-a-policy-line' do
    entry = policy_entry

    expect(entry).to match(/read the job summary/i)
    expect(entry).to include('Policy on pull request')
    expect(entry).to match(/pull request[^.]*(?:apply|release)/i)
    expect(entry).to match(/never apply[^.]*locally/i)
    expect(entry).to match(/`policy: error`[^.]*run `drift\.yml` again by hand once[^.]*(?:tell|maintainer)/i)
    expect(entry).to match(/maintainer[^.]*repeats/i)
  end

  it 'holds no email address, secret, token or account id in the entry',
     requirement: 'the-runbook-explains-a-policy-failure-of-a-drift-run',
     scenario: 'the-entry-holds-no-email-address-secret-or-token' do
    entry = policy_entry

    expect(entry).not_to include('@')
    expect(entry).not_to match(/ghp_|github_pat_|AKIA/)
    expect(entry).not_to match(/\b\d{12}\b/)
  end
end
