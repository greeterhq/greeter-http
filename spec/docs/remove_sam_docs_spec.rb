# frozen_string_literal: true

require 'spec_helper'

# Red tests for the remove-sam change (design.md D10 and Migration Plan). They
# verify no OpenSpec scenario, so they carry no requirement tag: the docs say how
# to work without SAM, and the runbook lists the user's steps to finish removing it.
RSpec.describe 'remove-sam docs' do
  let(:repo_root) { File.expand_path('../..', __dir__) }

  def read(relative)
    path = File.join(repo_root, relative)
    expect(File).to exist(path), "#{relative} is missing"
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

  # The text of each numbered step: from "1. " to the next numbered step.
  def steps(body)
    body.split(/^(?=\d+\. )/).grep(/\A\d+\. /)
  end

  describe 'the runbook section "Remove SAM"' do
    let(:section) { sections(read('docs/runbooks/adopt-terraform.md')).find { |heading, _| heading == 'Remove SAM' } }
    let(:numbered) { steps(section.to_a.last.to_s) }

    it 'lists the four user steps in order, each with a check and a recovery', :aggregate_failures do
      expect(section).not_to be_nil, 'docs/runbooks/adopt-terraform.md has no "## Remove SAM" section'
      expect(numbered.size).to eq(4), "Remove SAM has #{numbered.size} numbered steps, expected 4"

      merge, variable, release, version = numbered
      expect(merge.to_s).to match(/\bmerge\b/i)
      expect(variable.to_s).to include('gh variable delete STAGE_STACK_NAME --repo greeterhq/greeter-http')
      expect(release.to_s).to include('v0.5.35', 'import 0, add 0, change 1, destroy 0')
      expect(version.to_s).to include('lt3r6l2x4k', 'dhsuw1brrc', 'X-Greeter-Synthetic: true',
                                      'x-greeter-version: 0.5.35')
      numbered.each_with_index do |step, index|
        expect(step).to include('Check:', 'If it fails:'), "step #{index + 1} needs a Check: and an If it fails: line"
      end
    end
  end

  it 'leaves no SAM in README.md and documents local development with rackup', :aggregate_failures do
    readme = read('README.md')

    expect(readme.scan(/^.*\bSAM\b.*$/)).to eq([]), 'README.md still mentions SAM'
    expect(readme).not_to include('infra/template.yaml')
    expect(readme).not_to include('env.json')
    expect(readme).to include('bundle exec rackup')
  end

  it 'leaves no SAM, CloudFormation or template in docs/observability.md', :aggregate_failures do
    observability = read('docs/observability.md')

    expect(observability.scan(/^.*\bSAM\b.*$/)).to eq([]), 'docs/observability.md still mentions SAM'
    expect(observability.scan(/^.*cloudformation.*$/i)).to eq([]), 'docs/observability.md still names CloudFormation'
    expect(observability).not_to include('infra/template.yaml')
  end

  it 'keeps ADR 0004 Accepted' do
    status = sections(read('docs/adr/0004-terraform-replaces-sam.md')).find { |heading, _| heading == 'Status' }

    expect(status.to_a.last.to_s.strip).to start_with('Accepted')
  end
end
