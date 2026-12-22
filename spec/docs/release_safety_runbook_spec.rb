# frozen_string_literal: true

require 'spec_helper'

# Red tests for the release-safety change (design.md D4 and finding 12).
#
# Reads docs/runbooks/adopt-terraform.md, README.md, .github/workflows/cd.yml and
# .github/workflows/ci.yml as text. No OpenSpec scenario describes the
# documentation, so no example carries a scenario tag.
RSpec.describe 'release-safety documentation' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:gate_line) { 'settings change only through apply on merge (runbook)' }

  def read(*path) = File.read(File.join(root, *path))

  def runbook = read('docs', 'runbooks', 'adopt-terraform.md')

  # The body of the "## <heading>" or "### <heading>" section.
  def section(text, heading)
    level = heading.start_with?('### ') ? '### ' : '## '
    name = heading.delete_prefix(level)
    body = text.split(/^(?=#{level})/).find { |part| part.start_with?("#{level}#{name}\n") }
    expect(body).not_to be_nil, "no section #{heading.inspect}"
    body.to_s
  end

  def apply_on_merge = section(runbook, 'Apply on merge')

  def entries(text) = text.split(/\n\s*\n/)

  def flat(text) = text.gsub(/\s+/, ' ')

  # The comment lines of a workflow, without the leading marks.
  def comments(name) = read('.github', 'workflows', name).lines.grep(/\A\s*#/).map { |l| l.sub(/\A\s*#+ ?/, '') }

  it 'corrects the Releases paragraph: a tag cut before a merged function setting fails with the gate line' do
    paragraph = entries(apply_on_merge).find { |entry| entry.start_with?('Releases.') }

    expect(paragraph).not_to be_nil, 'the section has no "Releases." paragraph'
    text = flat(paragraph)
    expect(text).not_to include('misleading')
    expect(text).not_to include('`cd.yml` is not changed')
    expect(text).to include(gate_line)
    expect(text).to match(/new tag/i)
    expect(text).to include('commit that holds the merge')
    expect(text).to include('restore-stage')
  end

  it 'says what to do when CD stops at the CI check, with the exact dispatch command and a placeholder tag' do
    text = flat(apply_on_merge)

    expect(text).to match(/stops at the CI check/i)
    expect(text).to include('gh release view')
    expect(text).to match(/re-run[^.]*failed[^.]*(?:jobs|CI)/i)
    expect(text).to match(/-f event_type=deploy-release -f 'client_payload\[tag\]=(?:<tag>|vX\.Y\.Z)'/)
    expect(text).to include('gh api repos/greeterhq/greeter-http/dispatches -f event_type=deploy-release')
    ['was not found', 'did not succeed', 'did not finish in 15 minutes', 'could not read'].each do |message|
      expect(text).to include(message), "the CI-check paragraph does not cover #{message.inspect}"
    end
  end

  it 'shows no token in the runbook text' do
    expect(runbook).not_to match(/\b(?:ghp_|github_pat_|gho_|ghs_)\w/)
  end

  it 'names the function code in "A release that needs another change"' do
    text = flat(section(runbook, '### A release that needs another change'))

    expect(text).to include("update of the function's code")
  end

  it 'gives "Roll back prod" the root of the newest main commit whose apply.yml run applied to prod' do
    text = flat(section(runbook, '### Roll back prod'))

    expect(text).to include('newest `main` commit whose `apply.yml` run applied to prod')
    expect(text).to include('<failed>')
  end

  it 'no longer says in README.md that cd.yml does not check CI, and limits the release gate to code' do
    readme = flat(read('README.md'))

    expect(readme).not_to include('`cd.yml` does not check CI itself')
    expect(readme).to include("passes only an update of the function's code")
  end

  it 'limits the release gate to the function code in docs/observability.md' do
    text = flat(read('docs', 'observability.md'))

    expect(text).not_to include("gate passes only the function's update")
    expect(text).to include("gate passes only an update of the function's code")
  end

  it 'names the CI check in the comments of cd.yml and the wait in the comments of ci.yml' do
    cd = comments('cd.yml').join("\n")
    ci = comments('ci.yml').join("\n")

    expect(cd).to match(/resolve[^\n]*CI/)
    expect(cd).to include('CI run')
    expect(cd).not_to include("passes only the function's update")
    expect(cd).to include("function's code")
    expect(cd).to include('function setting')
    expect(flat(ci)).to match(/CD waits for (?:this|the) whole (?:CI )?run/)
  end
end
