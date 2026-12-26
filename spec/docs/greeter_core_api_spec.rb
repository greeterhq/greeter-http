# frozen_string_literal: true

require 'spec_helper'
require_relative '../support/greeter_core_api_check'

# Red tests for the docs-follow-ups change (capability: dependency-scanning),
# requirement "The greeter-core API description names the locked version".
#
# vendor/greeter-core-api.md is read as text and checked against the
# greeter-core version of Gemfile.lock and against the loaded gem. The two
# examples without metadata are design examples (design.md D1, E1 and E2), not
# OpenSpec scenarios.
RSpec.describe 'greeter-core API description' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:api_text) { File.read(File.join(repo_root, 'vendor', 'greeter-core-api.md')) }
  let(:locked) { GreeterCoreApiCheck.locked_version(File.read(File.join(repo_root, 'Gemfile.lock'))) }

  def fixture(name) = File.read(File.join(repo_root, 'spec', 'fixtures', 'greeter_core_api', name))

  it 'names exactly the version Gemfile.lock resolves, in the title and in the generated-from sentence',
     requirement: 'the-greeter-core-api-description-names-the-locked-version',
     scenario: 'the-versions-in-the-file-equal-the-lockfile-version' do
    expect(locked).not_to be_nil, 'Gemfile.lock has no greeter-core line in specs:'

    expect(GreeterCoreApiCheck.version_problems(api_text, locked)).to eq([])
  end

  it 'reports a fixture text with an older version and nothing for the same text with the locked version',
     requirement: 'the-greeter-core-api-description-names-the-locked-version',
     scenario: 'a-fixture-text-with-an-older-version-is-reported' do
    older = fixture('older_version.md')
    problems = GreeterCoreApiCheck.version_problems(older, locked)

    expect(problems).not_to be_empty
    expect(problems.join("\n")).to include('0.1.2', locked)
    expect(GreeterCoreApiCheck.version_problems(older.gsub('0.1.2', locked), locked)).to eq([])
  end

  it 'documents VERSION and every documented Greeter::Core constant exists in the loaded gem',
     requirement: 'the-greeter-core-api-description-names-the-locked-version',
     scenario: 'every-documented-constant-exists-in-the-installed-gem' do
    expect(GreeterCoreApiCheck.documented_names(api_text)).to include('Greeter::Core::VERSION')
    expect(GreeterCoreApiCheck.constant_problems(api_text)).to eq([])
    expect(Greeter::Core::VERSION).to be_a(String).and eq(locked)
  end

  # E1 (design.md D1, R4): a text with no version fails the check.
  it 'fails a text that names no version' do
    problems = GreeterCoreApiCheck.version_problems(fixture('no_version.md'), locked)

    expect(problems).to include('the file names no version')
  end

  # E2 (design.md D1, R8): a Greeter::Core heading that is not a valid name fails
  # the check, is named, and is never looked up.
  it 'fails a heading that does not match the name pattern, names it and never looks it up' do
    looked_up = []
    resolver = lambda { |name|
      looked_up << name
      Object.const_get(name)
    }
    problems = GreeterCoreApiCheck.constant_problems(fixture('bad_heading.md'), resolver: resolver)

    expect(problems.size).to eq(1)
    expect(problems.first).to include('Greeter::Core::lower_case')
    expect(looked_up).to eq(['Greeter::Core::VERSION'])
  end
end
