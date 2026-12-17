# frozen_string_literal: true

require 'spec_helper'

# Red tests for the adopt-terraform change (capability: terraform-cutover).
#
# Reads the ADR and the runbook as text (design.md Migration Plan).
RSpec.describe 'adopt-terraform documents' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:adr_path) { File.join(repo_root, 'docs', 'adr', '0004-terraform-replaces-sam.md') }
  let(:runbook_path) { File.join(repo_root, 'docs', 'runbooks', 'adopt-terraform.md') }

  def read(path)
    expect(File.exist?(path)).to be(true), "#{path.delete_prefix("#{repo_root}/")} is missing"
    File.read(path)
  end

  # [[heading, body], ...] for each "## " section.
  def sections(text)
    text.split(/^(?=## )/).filter_map do |part|
      next unless part.start_with?('## ')

      heading, body = part.split("\n", 2)
      [heading.delete_prefix('## ').strip, body.to_s]
    end
  end

  # The text of each numbered step: from "1. " to the next numbered step or heading.
  def steps(text)
    text.split(/^(?=\d+\. |#)/).grep(/\A\d+\. /)
  end

  it 'records the decision, the CLI-created state bucket, import and the two allowed updates',
     requirement: 'the-decision-and-the-cutover-are-documented',
     scenario: 'the-adr-records-the-decision' do
    adr = read(adr_path)
    headings = sections(adr).map(&:first)

    expect(headings).to include('Status', 'Context', 'Decision', 'Consequences')
    expect(adr).to include('greeterhq-tfstate-757721680185-eu-west-2')
    expect(adr).to include('AWS CLI')
    expect(adr).to match(/\bimport/i)
    expect(adr).to include('source_code_hash', 'zip_file')
  end

  it 'has stage before prod, and a check and a recovery for every numbered step',
     requirement: 'the-decision-and-the-cutover-are-documented',
     scenario: 'every-runbook-step-has-a-check-and-a-recovery' do
    runbook = read(runbook_path)
    headings = sections(runbook).map(&:first)
    stage = headings.index { |heading| heading.match?(/\bstage\b/i) }
    prod = headings.index { |heading| heading.match?(/\bprod\b/i) }

    expect(stage).not_to be_nil, 'the runbook has no stage section'
    expect(prod).not_to be_nil, 'the runbook has no prod section'
    expect(stage).to be < prod
    all_steps = steps(runbook)
    expect(all_steps).not_to be_empty
    all_steps.each do |step|
      title = step.lines.first.strip
      expect(step).to match(/^\s*(\*\*)?Check(\*\*)?:/), "step without a Check line: #{title}"
      expect(step).to match(/^\s*(\*\*)?If it fails(\*\*)?:/), "step without an If it fails line: #{title}"
    end
  end

  it 'checks the state bucket before the first terraform init',
     requirement: 'the-decision-and-the-cutover-are-documented',
     scenario: 'the-runbook-checks-the-state-bucket-before-first-use' do
    runbook = read(runbook_path)
    first_init = runbook.index(/terraform\s+-chdir=\S+\s+init\b|\bTF init\b/)
    expect(first_init).not_to be_nil, 'the runbook runs no terraform init'
    before_init = runbook[0...first_init]

    expect(before_init).to include('greeterhq-tfstate-757721680185-eu-west-2')
    expect(before_init).to match(/versioning/i)
    expect(before_init).to include('Enabled')
    expect(before_init).to include('BlockPublicAcls', 'IgnorePublicAcls', 'BlockPublicPolicy', 'RestrictPublicBuckets')
    expect(before_init).to match(/encryption/i)
    expect(before_init).to include('aws:SecureTransport')
    expect(before_init).to match(/\bstop\b/i)
  end

  it 'keeps every cutover file under tmp/ and removes the plans per environment',
     requirement: 'the-decision-and-the-cutover-are-documented',
     scenario: 'cutover-files-stay-out-of-git-and-are-removed' do
    runbook = read(runbook_path)
    name = '[\w$<>{}.-]*'
    cutover_file = /#{name}(?:\.tfplan|lambda-#{name}\.zip|plan-#{name}\.json|-(?:before|after)\.json|-watch\.txt)\b/
    references = runbook.to_enum(:scan, cutover_file).map { Regexp.last_match }

    expect(references).not_to be_empty
    references.each do |match|
      prefix = runbook[[match.begin(0) - 4, 0].max...match.begin(0)]
      expect(prefix).to eq('tmp/'), "cutover file not under tmp/: #{match[0]}"
    end
    expect(runbook).not_to match(%r{-out=(?!"?\$PWD/tmp/)})

    environments = sections(runbook).select { |heading, _body| heading.match?(/\b(stage|prod)\b/i) }
    expect(environments.size).to be >= 2
    environments.each do |heading, body|
      expect(body).to match(/\brm\b[^\n]*\.tfplan/), "#{heading} does not remove its plan file"
      expect(body).to match(/\brm\b[^\n]*plan-[^\n]*\.json/), "#{heading} does not remove its plan JSON"
    end
  end
end
