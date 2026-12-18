# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the deploy-with-terraform change (capability: release-artifact).
#
# Parses the release job of .github/workflows/ci.yml (design.md D7, D11): the
# Lambda zip is built with Bundler in a staging directory, checked after it is
# zipped, and attached to a release that `gh release create` publishes only
# after every file is attached. The build itself is proven by the first release.
RSpec.describe 'CI release job: the Lambda zip' do
  let(:ci_path) { File.expand_path('../../.github/workflows/ci.yml', __dir__) }
  let(:jobs) { YAML.safe_load_file(ci_path, aliases: false).fetch('jobs') }
  let(:copied) { %w[lambda_function.rb lib collector.yaml Gemfile Gemfile.lock] }
  let(:checked) { %w[lambda_function.rb lib collector.yaml .bundle/config vendor/bundle/ruby/3.3.0] }

  def steps
    release = jobs['release']
    expect(release).not_to be_nil, 'ci.yml has no release job'
    release.fetch('steps', [])
  end

  def run_index(pattern) = steps.index { |step| step['run'].to_s.match?(pattern) }

  def expect_index(pattern, what)
    index = run_index(pattern)
    expect(index).not_to be_nil, "the release job has no step that #{what}"
    index
  end

  def install_index = expect_index(/bundle install/, 'runs bundle install')
  def zip_index = expect_index(/\bzip -q -r -X\b/, 'zips the staging directory')
  def release_index = expect_index(/gh release create/, 'runs gh release create')
  def dispatch_index = expect_index(/event_type=deploy-release/, 'sends the deploy-release dispatch')

  # The dist/ files a `gh release create` command attaches, with any shell
  # variable written as <tag>.
  def attached_files(command)
    command.scan(%r{dist/[^\s"']+}).map { |path| path.gsub(/\$\{?\w+\}?/, '<tag>') }
  end

  it 'installs the production bundle with Bundler in a staging directory, after every bundle exec, and runs no SAM',
     requirement: 'the-release-job-builds-the-lambda-zip-without-sam',
     scenario: 'the-zip-is-built-with-bundler-not-sam' do
    install = steps[install_index]['run']
    last_exec = steps.rindex { |step| step['run'].to_s.include?('bundle exec') }

    expect(steps.map { |step| step['uses'].to_s }).not_to include(a_string_starting_with('aws-actions/setup-sam'))
    expect(steps.filter_map { |step| step['run'] }.join("\n")).not_to match(/(^|[\s;&|(])sam\s/)
    expect(install).to include('dist/function', 'bundle config set --local deployment true',
                               'bundle config set --local without development:test',
                               'bundle config set --local path vendor/bundle')
    expect(last_exec).to be < install_index
  end

  it 'copies exactly the five function paths, keeps .bundle/config, zips at the root and writes the checksum',
     requirement: 'the-release-job-builds-the-lambda-zip-without-sam',
     scenario: 'the-zip-holds-only-the-function' do
    scripts = steps.filter_map { |step| step['run'] }.join("\n")
    copy_lines = scripts.lines.grep(%r{\bcp\b.*dist/function})
    sources = copy_lines.flat_map { |line| line.split - %w[cp -R -r -p] }.grep_v(%r{dist/function})

    expect(sources).to match_array(copied)
    expect(scripts).not_to match(%r{rm\s+-rf?\s+[^\n]*dist/function/\.bundle})
    expect(steps[zip_index]['run']).to include('cd dist/function', 'sha256sum')
    expect(install_index).to be < zip_index
  end

  it 'unzips the built zip and checks its layout after the zip step and before the release',
     requirement: 'the-release-job-builds-the-lambda-zip-without-sam',
     scenario: 'the-built-zip-is-checked-before-upload' do
    check = steps.each_with_index.find do |step, index|
      index > zip_index && step['run'].to_s.match?(/\bunzip\b/)
    end
    expect(check).not_to be_nil, 'no step unzips the built zip after the zip step'
    step, index = check

    checked.each { |path| expect(step['run']).to include(path) }
    expect(step['run']).to match(/exit 1|test -[ed]|\[ -[ed]/)
    expect(index).to be < release_index
  end

  it 'attaches exactly the zip, its checksum and the openapi.yaml pair, and mentions no SAM',
     requirement: 'the-release-job-builds-the-lambda-zip-without-sam',
     scenario: 'the-release-uploads-the-zip-and-no-tarball' do
    release = steps[release_index]

    expect(attached_files(release['run'])).to contain_exactly(
      'dist/greeter-http-<tag>.zip', 'dist/greeter-http-<tag>.zip.sha256', 'dist/openapi.yaml',
      'dist/openapi.yaml.sha256'
    )
    notes = [release['run'], *(release['env'] || {}).values].join("\n")
    expect(notes).not_to match(/\bsam\b/i)
    expect(steps.filter_map { |step| step['run'] }.join("\n")).not_to include('.tar.gz')
  end

  it 'publishes with gh release create --verify-tag and the tag from env, without the release action',
     requirement: 'the-release-job-builds-the-lambda-zip-without-sam',
     scenario: 'the-release-is-published-only-after-its-assets-are-attached' do
    release = steps[release_index]

    expect(release['run']).to include('--verify-tag')
    expect(release['run']).to match(/gh release create "?\$\{?TAG\}?"?/)
    expect(release.fetch('env', {})['TAG']).to eq('${{ github.ref_name }}')
    expect(release['run']).not_to include('${{')
    expect(steps.map { |step| step['uses'].to_s }).not_to include(a_string_starting_with('softprops/action-gh-release'))
  end

  it 'sends the deploy-release dispatch last, after the release step',
     requirement: 'the-release-job-builds-the-lambda-zip-without-sam',
     scenario: 'the-release-is-dispatched-only-after-it-is-published' do
    expect(dispatch_index).to eq(steps.size - 1)
    expect(release_index).to be < dispatch_index
    expect(steps.first(release_index).none? { |step| step['run'].to_s.include?('deploy-release') }).to be(true)
  end
end
