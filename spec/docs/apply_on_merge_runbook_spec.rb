# frozen_string_literal: true

require 'spec_helper'

# Red tests for the apply-on-merge change (capability: apply-on-merge),
# requirement "The runbook explains apply on merge and its recovery"
# (tasks.md 1.6).
#
# Reads docs/runbooks/adopt-terraform.md as text. The section "Apply on merge"
# names the three gates, the approval of prod, the recovery, and what the user
# must know about one maintainer (design.md D8, D9, D10, S1 to S8).
RSpec.describe 'apply-on-merge runbook' do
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

  # The paragraphs and list items of a text.
  def entries(text) = text.split(/\n\s*\n|\n(?=\s*[-*] )|\n(?=\s*\d+\. )/)

  it 'names the three gates in order, that stage applies before prod, and that prod waits for its reviewer',
     requirement: 'the-runbook-explains-apply-on-merge-and-its-recovery',
     scenario: 'the-section-names-the-gates-and-the-approval-of-prod' do
    expect(runbook.scan(/^## Apply on merge$/).size).to eq(1), 'the heading does not appear exactly once'
    text = section('Apply on merge')
    gates = [/stateful[- ]destroy/i, /policy (?:check|step)|conftest/i, /digest/i]
    positions = gates.map { |pattern| text.index(pattern) }

    expect(positions).to all(be_a(Integer)), 'the section does not name the three gates'
    expect(positions).to eq(positions.sort), 'the three gates are not named in order'
    expect(text).to match(/stage[^.]*\b(?:before|then|first)\b[^.]*prod|prod[^.]*\bafter\b[^.]*stage/i)
    approval = entries(text).find do |entry|
      entry.match?(/approv/i) && entry.include?('`prod`') && entry.match?(/reviewer/i)
    end
    expect(approval).not_to be_nil, 'no sentence says prod waits for the approval of its reviewer'
  end

  it 'says nothing is applied after a failed gate, how to recover, and what a re-run or a missing permission does',
     requirement: 'the-runbook-explains-apply-on-merge-and-its-recovery',
     scenario: 'the-section-explains-recovery-and-a-missing-permission' do
    text = section('Apply on merge')

    expect(text).to match(/nothing is applied/i)
    expect(text).to match(/new pull request[^.]*(?:touch|change)[^.]*Terraform[^.]*(?:applies|apply)[^.]*merge/i)
    expect(text).to match(/re-run[^.]*applies nothing/i)
    expect(text).to match(/`apply\.yml`[^.]*lock file[^.]*applies nothing/i)
    permission = entries(text).find { |entry| entry.include?('infra/terraform/shared') && entry.match?(/IAM/) }
    expect(permission).not_to be_nil, 'no sentence says a missing CD permission is fixed in infra/terraform/shared'
    expect(permission).to match(/fails? at the apply/i)
    # tasks.md 3.1, design.md D8 and S8: one maintainer, and a pull request planned during an earlier apply.
    one_maintainer = entries(text).find { |entry| entry.include?('prevent self-review') && entry.match?(/\boff\b/i) }
    expect(one_maintainer).not_to be_nil, 'no sentence says prevent self-review stays off'
    expect(one_maintainer).to match(/one maintainer/i)
    expect(text).to match(/second maintainer/i)
    expect(text).to match(/earlier apply[^.]*finish[^.]*update[^.]*branch/i)
  end

  it 'holds no email address, secret, token or account id',
     requirement: 'the-runbook-explains-apply-on-merge-and-its-recovery',
     scenario: 'the-section-holds-no-email-address-secret-or-token' do
    text = section('Apply on merge')

    expect(text).not_to include('@')
    expect(text).not_to match(/ghp_|github_pat_|AKIA/)
    expect(text).not_to match(/\b\d{12}\b/)
  end
end
