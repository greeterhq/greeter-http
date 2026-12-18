# frozen_string_literal: true

require 'spec_helper'

# Red tests for the deploy-with-terraform change (capability: terraform-deploy).
#
# Reads docs/runbooks/adopt-terraform.md as text. The section "Deploy and roll
# back with Terraform" gives the user's steps to turn CD on (design.md
# Migration Plan). The untagged examples are the step 1 correction of "Adopt the
# shared roles" (design.md Context) and the security check S5; neither is an
# OpenSpec scenario.
RSpec.describe 'deploy-with-terraform runbook' do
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

  # The numbered steps of a text: from "1. " to the next numbered step or heading.
  def steps(text)
    text.split(/^(?=\d+\. |#)/).grep(/\A\d+\. /)
  end

  # The numbered steps before the section's first "### " subsection.
  def turn_on_steps
    steps(section('Deploy and roll back with Terraform').split(/^### /).first)
  end

  it 'gives the steps to turn CD on in order, each with a check and a recovery',
     requirement: 'cd-deploys-each-environment-by-applying-a-saved-plan',
     scenario: 'the-runbook-gives-the-order-to-turn-cd-on' do
    found = turn_on_steps

    expect(found.size).to eq(5), "expected 5 numbered steps, found #{found.size}"
    merge, variables, immutability, enable, release = found
    expect(merge).to match(/\bmerge/i)
    expect(variables).to include('gh variable set AWS_DEPLOY_ROLE_ARN --env stage', 'cd_stage_role_arn',
                                 'gh variable set AWS_DEPLOY_ROLE_ARN --env prod', 'cd_prod_role_arn',
                                 'gh variable delete AWS_DEPLOY_ROLE_ARN')
    expect(immutability).to match(/immutab/i)
    expect(enable).to include('gh workflow enable cd.yml')
    expect(release).to match(/\brelease\b/i).and match(/git (tag|push)/)
    found.each do |step|
      title = step.lines.first.strip
      expect(step).to match(/^\s*(\*\*)?Check(\*\*)?:/), "step without a Check line: #{title}"
      expect(step).to match(/^\s*(\*\*)?If it fails(\*\*)?:/), "step without an If it fails line: #{title}"
    end
  end

  # design.md Context: CD runs on the default branch, so the environments need
  # only the main branch policy.
  it 'expects only the main branch policy in "Adopt the shared roles" step 1' do
    first = steps(section('Adopt the shared roles')).first.to_s

    expect(first).to include('{"name":"main","type":"branch"}')
    expect(first).not_to include('{"name":"v*","type":"tag"}')
  end

  # S5: assets are locked at publish, so a bad release is fixed forward.
  it 'turns on release immutability before CD is enabled and says a bad release is fixed forward' do
    found = turn_on_steps
    immutability = found.index { |step| step.match?(/immutab/i) }
    enable = found.index { |step| step.include?('gh workflow enable cd.yml') }
    text = section('Deploy and roll back with Terraform')

    expect(immutability).not_to be_nil, 'no step turns on release immutability'
    expect(enable).not_to be_nil, 'no step enables CD'
    expect(immutability).to be < enable
    expect(text).to match(/cannot be reused/i)
    expect(text).to match(/new patch tag/i)
  end
end
