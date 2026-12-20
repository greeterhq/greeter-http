# frozen_string_literal: true

require 'spec_helper'

# Red tests for the plan-on-pull-request change (capability:
# plan-on-pull-request).
#
# Reads docs/runbooks/adopt-terraform.md as text. The section "Plan on pull
# request" gives the user's five steps in order, each with a Check and an If it
# fails line, and the last one sets the six required status checks of the
# ruleset main-protection.
RSpec.describe 'plan-on-pull-request runbook' do
  let(:runbook_path) { File.expand_path('../../docs/runbooks/adopt-terraform.md', __dir__) }
  let(:contexts) do
    ['Linting', 'Terraform', 'Functional Test', 'OpenSpec', 'Terraform plan (stage)', 'Terraform plan (prod)']
  end

  CHECK_LINE = /^\s*(\*\*)?Check(\*\*)?:/
  RECOVERY_LINE = /^\s*(\*\*)?If it fails(\*\*)?:/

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

  # The numbered steps of the section: from "1. " to the next numbered step or heading.
  def found_steps
    found = section('Plan on pull request').split(/^(?=\d+\. |#)/).grep(/\A\d+\. /)
    expect(found.size).to eq(5), "expected 5 numbered steps, found #{found.size}"
    found
  end

  it 'gives the five steps to turn on plan on pull request in order',
     requirement: 'the-runbook-turns-on-plan-on-pull-request',
     scenario: 'the-steps-are-in-order' do
    apply, variable, label, test_pr, ruleset = found_steps

    expect(apply).to include('TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"',
                             'bin/tf-plan-check --shared', 'plan-check: import 0, add 2, change 0, destroy 0',
                             'module.plan_role.aws_iam_role.this', 'module.plan_role.aws_iam_role_policy.this')
    expect(apply).to match(/\bapply\b/)
    expect(variable).to include('gh variable set AWS_PLAN_ROLE_ARN --repo greeterhq/greeter-http ' \
                                '--body "$(TFS output -raw plan_role_arn)"')
    expect(label).to include('gh label create allow-stateful-destroy --repo greeterhq/greeter-http --description ' \
                             '"Approve deleting or replacing a stateful resource in a Terraform plan" --color D93F0B')
    expect(test_pr).to include('infra/terraform/greeter-http/main.tf',
                               'plan-check: import 0, add 0, change 0, destroy 0', 'plan-digest:')
    [/comment line/i, /Lambda function/i, /second push/i, /same comment/i, /lookup failed/i, /admin/i, /approval/i]
      .each { |pattern| expect(test_pr).to match(pattern) }
    expect(ruleset).to include('gh api', 'main-protection')
  end

  it 'gives each step a Check line and an If it fails line, and removes the tmp/ files it writes',
     requirement: 'the-runbook-turns-on-plan-on-pull-request',
     scenario: 'each-step-has-a-check-and-a-recovery' do
    steps = found_steps
    steps.each_with_index do |step, index|
      title = step.lines.first.strip
      expect(step).to match(CHECK_LINE), "step without a Check line: #{title}"
      expect(step).to match(RECOVERY_LINE), "step without an If it fails line: #{title}"
      kept = step.scan(%r{tmp/[\w.-]+}).uniq.reject do |file|
        "#{step}#{steps[index + 1]}".match?(/\brm\b[^\n]*#{Regexp.escape(file)}/)
      end
      expect(kept).to eq([]), "step #{index + 1} leaves files in tmp/"
    end
  end

  it 'writes back the ruleset with the six strict checks and checks them',
     requirement: 'the-runbook-turns-on-plan-on-pull-request',
     scenario: 'the-ruleset-command-lists-the-six-checks' do
    last = found_steps.last

    expect(last).to include('gh api repos/greeterhq/greeter-http/rulesets', '--method PUT', '--input',
                            'required_status_checks', 'strict_required_status_checks_policy', *contexts)
    expect(last).to match(/strict_required_status_checks_policy\W+true/)
    check = last[/#{CHECK_LINE}.*?(?=#{RECOVERY_LINE}|\z)/m]
    expect(check).not_to be_nil, 'the last step has no Check line'
    expect(check).to include('Terraform plan (stage)', 'Terraform plan (prod)', 'strict')
  end
end
