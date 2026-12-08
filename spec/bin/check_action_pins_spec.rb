# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'

# Runs bin/check-action-pins as a subprocess on fixture workflows in
# spec/fixtures/action_pins/ (add-dependency-scanning). The script prints
# "FILE:LINE: ACTION: reason" per problem and exits 1, or exits 0.
RSpec.describe 'bin/check-action-pins' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:script) { File.join(repo_root, 'bin', 'check-action-pins') }
  let(:fixtures) { 'spec/fixtures/action_pins' }

  def check(*names)
    Open3.capture2e(RbConfig.ruby, script, *names.map { |name| "#{fixtures}/#{name}" }, chdir: repo_root)
  end

  def location(name, text)
    index = File.readlines(File.join(repo_root, fixtures, name)).index { |line| line.include?(text) }
    "#{fixtures}/#{name}:#{index.to_i + 1}"
  end

  it 'reports the file, line and action of a tag-only reference',
     :aggregate_failures,
     requirement: 'every-action-is-pinned-to-a-commit-sha',
     scenario: 'tag-only-action-fails-the-pin-check' do
    output, status = check('tag_only.yml')

    expect(status.success?).to be(false)
    expect(output).to include(location('tag_only.yml', 'actions/checkout@v5'), 'actions/checkout@v5')
    expect(output).not_to include('ruby/setup-ruby')
  end

  it 'reports a SHA with no exact tag comment and a SHA shorter than 40 characters',
     :aggregate_failures,
     requirement: 'every-action-is-pinned-to-a-commit-sha',
     scenario: 'sha-without-an-exact-tag-comment-fails-the-pin-check' do
    output, status = check('sha_without_comment.yml', 'short_sha.yml')

    expect(status.success?).to be(false)
    expect(output).to include(location('sha_without_comment.yml', 'actions/checkout@'),
                              'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1')
    expect(output).to include(location('short_sha.yml', 'actions/checkout@'), 'actions/checkout@3d3c42e')
  end

  it 'accepts a greeter-acceptance reusable workflow only on a vX.Y.Z tag',
     :aggregate_failures,
     requirement: 'every-action-is-pinned-to-a-commit-sha',
     scenario: 'acceptance-reusable-workflows-stay-on-a-suite-tag' do
    output, status = check('acceptance_refs.yml')

    expect(status.success?).to be(false)
    expect(output).to include(location('acceptance_refs.yml', 'suite.yml@main'),
                              location('acceptance_refs.yml', 'suite.yml@3d3c42e'))
    expect(output).not_to include(location('acceptance_refs.yml', 'suite.yml@v1.2.3'))
  end

  it 'accepts a major tag comment only for aws-actions/setup-sam',
     :aggregate_failures,
     requirement: 'every-action-is-pinned-to-a-commit-sha',
     scenario: 'major-only-action-accepts-a-major-tag-comment' do
    output, status = check('major_only.yml')

    expect(status.success?).to be(false)
    expect(output).to include(location('major_only.yml', 'actions/checkout@'), 'actions/checkout@',
                              'SHA has no exact vX.Y.Z tag comment')
    expect(output).not_to include('aws-actions/setup-sam')
  end
end
