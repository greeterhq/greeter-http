# frozen_string_literal: true

require 'spec_helper'

# Red tests for the cost-on-pull-request change (capability:
# cost-on-pull-request), requirements r1 (the check is not required) and r6 of
# tasks.md group 1.
#
# Reads docs/runbooks/adopt-terraform.md as text. The section "Cost on pull
# request" gives the user's three steps in order, each with a Check and an If it
# fails line, and carries the warnings of design.md S1, S5 and S6. It never
# holds a token value.
RSpec.describe 'cost-on-pull-request runbook' do
  let(:runbook_path) { File.expand_path('../../docs/runbooks/adopt-terraform.md', __dir__) }
  let(:set_secret) { 'gh secret set INFRACOST_CLI_AUTHENTICATION_TOKEN --repo greeterhq/greeter-http' }
  let(:check_line) { /^\s*(\*\*)?Check(\*\*)?:/ }
  let(:recovery_line) { /^\s*(\*\*)?If it fails(\*\*)?:/ }

  # Stops the example with one clean failure, also inside :aggregate_failures.
  def missing!(message) = raise(RSpec::Expectations::ExpectationNotMetError, message)

  def runbook
    missing!('docs/runbooks/adopt-terraform.md is missing') unless File.exist?(runbook_path)
    File.read(runbook_path)
  end

  # The body of the "## <heading>" section, up to the next "## " heading.
  def section(heading = 'Cost on pull request')
    body = runbook.split(/^(?=## )/).find { |part| part.start_with?("## #{heading}\n") }
    missing!("the runbook has no section \"#{heading}\"") unless body
    body.to_s
  end

  # The numbered steps: from "1. " to the next numbered step or heading.
  def found_steps
    found = section.split(/^(?=\d+\. |#)/).grep(/\A\d+\. /)
    missing!("expected 3 numbered steps, found #{found.size}") unless found.size == 3
    found
  end

  def check_part(step) = step[/Check(?:\*\*)?:(.*?)(?=If it fails|\z)/m, 1].to_s

  it 'says that Infracost is not a required status check and edits no ruleset',
     :aggregate_failures,
     requirement: 'the-cost-workflow-runs-on-pull-requests-with-least-privilege-and-no-aws-access',
     scenario: 'infracost-is-not-a-required-check' do
    text = section

    expect(text).to match(/Infracost`?[^.]{0,40}not a required (status )?check/i)
    expect(text).not_to match(/rulesets|--method\s+(PUT|PATCH|POST)/i)
  end

  it 'gives the three steps to turn on cost on pull request in order',
     :aggregate_failures,
     requirement: 'the-runbook-turns-on-cost-on-pull-request',
     scenario: 'the-steps-are-in-order' do
    token, test_pr, rotate = found_steps

    expect(token).to include('Organization settings', 'CLI tokens', 'Create CLI v2 tokens', 'greeter-http-ci',
set_secret)
    expect(check_part(token)).to include('gh secret list --repo greeterhq/greeter-http')
    expect(test_pr).to include('infra/terraform/greeter-http/main.tf', 'comment line', 'Infracost',
                               'greeter-http-stage', 'greeter-http-prod')
    expect(rotate).to include('greeter-http-ci', set_secret)
    expect(rotate).to match(/revoke/i)
    expect(rotate).to match(/re-run/i)
  end

  it 'gives every step a Check line and an If it fails line',
     :aggregate_failures,
     requirement: 'the-runbook-turns-on-cost-on-pull-request',
     scenario: 'each-step-has-a-check-and-a-recovery' do
    expect(found_steps).to all(match(check_line))
    expect(found_steps).to all(match(recovery_line))
  end

  it 'never holds a token value and says that gh asks for it at a prompt',
     :aggregate_failures,
     requirement: 'the-runbook-turns-on-cost-on-pull-request',
     scenario: 'the-token-never-appears-in-the-section' do
    text = section
    commands = text.lines.grep(/gh secret set/)

    expect(commands).not_to be_empty
    expect(commands.grep(/--body|\s-b\s/)).to be_empty
    expect(text).to match(/prompt/i)
    expect(text).to match(/paste/i)
    expect(text).not_to match(/ico-|[A-Za-z0-9]{32,}/)
  end

  it 'says which changes need review and how to read the Actions permissions',
     :aggregate_failures,
     requirement: 'the-runbook-turns-on-cost-on-pull-request',
     scenario: 'the-section-says-which-changes-need-review' do
    text = section

    expect(text).to match(/branch of this repository/i)
    expect(text).to include('.github/workflows/cost.yml')
    expect(text).to match(/read the token/i)
    expect(text).to match(/revocable/i)
    expect(text).to include('.github/workflows/', 'infracost.yml', 'infra/terraform/')
    expect(text).to match(/container/i)
    expect(text).to include('gh api repos/greeterhq/greeter-http/actions/permissions/workflow',
                            'can_approve_pull_request_reviews', 'default_workflow_permissions')
  end
end
