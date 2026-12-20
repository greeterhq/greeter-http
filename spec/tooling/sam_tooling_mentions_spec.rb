# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

# Red tests for the remove-sam change (capability: terraform-cutover,
# design.md D1). The check lives in this file so that the allowlist holds only
# specs that test for absence. It reads the files git tracks and reports every
# line that names SAM tooling, outside the excluded paths and the allowlist.
module SamToolingMentions
  TERMS = ['sam deploy', 'sam build', 'sam local', 'aws-actions/setup-sam', 'cloudformation', 'describe-stacks',
           'infra/template.yaml'].freeze
  PATTERN = Regexp.new(Regexp.union(TERMS).source, Regexp::IGNORECASE)

  # Path prefixes that are never scanned, with the reason.
  EXCLUDED_PREFIXES = {
    'docs/adr/' => 'Accepted decisions, kept as written.',
    'openspec/' => 'Specs and archived changes record the cutover; main-spec text changes only at archive.',
    'infra/terraform/inventory/' => 'Recorded live values, including the aws:cloudformation:* tags.',
    'CHANGELOG' => 'Release history.'
  }.freeze

  # Single files that are never scanned, with the reason.
  EXCLUDED_FILES = {
    'docs/runbooks/adopt-terraform.md' => 'The cutover record.',
    '.talismanrc' => 'Talisman checksum list, maintained by the user.'
  }.freeze

  # Specs that test for absence, so they name what must be absent.
  ALLOWLIST = {
    'spec/tooling/sam_tooling_mentions_spec.rb' => 'The check itself holds the patterns.',
    'spec/workflows/cd_terraform_deploy_spec.rb' => 'Tests that no CD job uses setup-sam, aws cloudformation or SAM.',
    'spec/workflows/ci_release_zip_spec.rb' => 'Tests that the release job uses no setup-sam.',
    'spec/perf/cloudwatch_init_duration_spec.rb' => 'Tests that the perf script makes no CloudFormation call.',
    'spec/docs/remove_sam_docs_spec.rb' => 'Tests that the docs no longer name SAM, CloudFormation or the template.'
  }.freeze

  SYMLINK_MODE = '120000'

  module_function

  # @param root [String] a git work tree
  # @return [Array<String>] one "<path>:<line>: <text>" per matching line
  def call(root:)
    tracked(root).flat_map { |path| matches(root, path) }
  end

  # Tracked paths, without symlinks (mode 120000) and skipped paths. Reading a
  # symlink would print the lines of the file it points to.
  def tracked(root)
    output, status = Open3.capture2('git', '-C', root, 'ls-files', '-s', '-z')
    raise "git ls-files failed in #{root}" unless status.success?

    output.split("\0").filter_map do |entry|
      meta, path = entry.split("\t", 2)
      next if meta.split.first == SYMLINK_MODE || skipped?(path)

      path
    end
  end

  def skipped?(path)
    EXCLUDED_PREFIXES.keys.any? { |prefix| path.start_with?(prefix) } ||
      EXCLUDED_FILES.key?(path) || ALLOWLIST.key?(path)
  end

  # Matching lines of one file; a file missing from the work tree, a symlink or
  # a binary file (one holding a NUL byte) has none.
  def matches(root, path)
    full = File.join(root, path)
    return [] if File.symlink?(full) || !File.file?(full)

    content = File.binread(full)
    return [] if content.include?("\0")

    content.force_encoding(Encoding::UTF_8).scrub.each_line.with_index(1).filter_map do |line, number|
      "#{path}:#{number}: #{line.strip}" if PATTERN.match?(line)
    end
  end
end

RSpec.describe 'SAM tooling mentions' do
  let(:repo_root) { File.expand_path('../..', __dir__) }

  # A temporary git repository with the given files added (not committed).
  def with_repo(files)
    Dir.mktmpdir('sam-mentions') do |dir|
      Open3.capture2e('git', 'init', '-q', dir)
      files.each do |path, text|
        full = File.join(dir, path)
        FileUtils.mkdir_p(File.dirname(full))
        File.write(full, text)
      end
      yield dir
    end
  end

  def git_add(dir, *paths)
    _out, status = Open3.capture2e('git', '-C', dir, 'add', '--', *paths)
    expect(status.success?).to be(true), "git add failed in #{dir}"
  end

  it 'reports a mention outside the excluded paths with its file and line',
     requirement: 'no-tracked-file-mentions-sam-tooling',
     scenario: 'a-mention-outside-the-excluded-paths-fails-and-is-named' do
    with_repo('README.md' => "# Service\n\nsam build --use-container\n") do |dir|
      git_add(dir, 'README.md')

      expect(SamToolingMentions.call(root: dir)).to eq(['README.md:3: sam build --use-container'])
    end
  end

  it 'matches the terms whatever their case',
     requirement: 'no-tracked-file-mentions-sam-tooling',
     scenario: 'matching-ignores-case' do
    lines = ['CloudFormation stack', 'aws cloudformation describe-stacks', 'see INFRA/TEMPLATE.YAML']
    with_repo('notes.md' => "#{lines.join("\n")}\n") do |dir|
      git_add(dir, 'notes.md')

      expect(SamToolingMentions.call(root: dir))
        .to eq(lines.each_with_index.map { |line, index| "notes.md:#{index + 1}: #{line}" })
    end
  end

  it 'skips the excluded paths, the allowlist, untracked files and tracked symlinks',
     requirement: 'no-tracked-file-mentions-sam-tooling',
     scenario: 'excluded-paths-are-not-scanned' do
    skipped = %w[docs/adr/0009-example.md openspec/specs/example/spec.md infra/terraform/inventory/example.json
                 CHANGELOG.md] + SamToolingMentions::EXCLUDED_FILES.keys + SamToolingMentions::ALLOWLIST.keys
    with_repo(skipped.to_h { |path| [path, "sam deploy\n"] }.merge('scratch.md' => "sam deploy\n")) do |dir|
      Dir.mktmpdir('sam-mentions-outside') do |outside|
        target = File.join(outside, 'outside.md')
        File.write(target, "sam deploy\n")
        File.symlink(target, File.join(dir, 'link.md'))
        git_add(dir, *skipped, 'link.md')

        expect(SamToolingMentions.call(root: dir)).to eq([])
      end
    end
  end

  it 'finds no SAM tooling outside the excluded paths in this repository',
     requirement: 'no-tracked-file-mentions-sam-tooling',
     scenario: 'the-repository-mentions-no-sam-tooling-outside-the-excluded-paths' do
    problems = SamToolingMentions.call(root: repo_root)

    expect(problems).to be_empty, "SAM tooling is still mentioned:\n#{problems.join("\n")}"
  end
end
