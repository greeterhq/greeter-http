# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Structural checks on .github/dependabot.yml (add-dependency-scanning).
# DEPENDABOT_CONFIG points the spec at another file (to prove it can fail).
RSpec.describe '.github/dependabot.yml' do
  let(:path) do
    ENV.fetch('DEPENDABOT_CONFIG', File.expand_path('../../.github/dependabot.yml', __dir__))
  end

  def config
    expect(File.file?(path)).to be(true), '.github/dependabot.yml is missing'
    File.file?(path) ? YAML.safe_load_file(path) : {}
  end

  def updates
    config.fetch('updates', [])
  end

  def ecosystem(name)
    updates.find { |update| update['package-ecosystem'] == name } || {}
  end

  def ignored_names(update)
    Array(update['ignore']).map { |entry| entry['dependency-name'] }
  end

  it 'updates bundler and github-actions weekly',
     :aggregate_failures,
     requirement: 'dependabot-opens-update-prs-for-bundler-and-github-actions',
     scenario: 'both-ecosystems-update-weekly' do
    expect(config['version']).to eq(2)
    expect(updates.map { |update| update['package-ecosystem'] }).to contain_exactly('bundler', 'github-actions')
    updates.each do |update|
      expect(update['directory']).to eq('/')
      expect(update.dig('schedule', 'interval')).to eq('weekly')
    end
  end

  it 'groups minor and patch updates and labels the pull requests dependencies',
     :aggregate_failures,
     requirement: 'dependabot-opens-update-prs-for-bundler-and-github-actions',
     scenario: 'minor-and-patch-updates-are-grouped-and-labelled' do
    expect(updates).not_to be_empty
    updates.each do |update|
      update_types = update.fetch('groups', {}).values.map { |group| group['update-types'].to_a.sort }
      expect(update_types).to eq([%w[minor patch]])
      expect(update['labels']).to eq(['dependencies'])
    end
  end

  it 'ignores the greeter-acceptance suite on github-actions only',
     :aggregate_failures,
     requirement: 'dependabot-opens-update-prs-for-bundler-and-github-actions',
     scenario: 'dependabot-leaves-the-acceptance-suite-to-the-owner' do
    expect(ignored_names(ecosystem('github-actions'))).to include('greeterhq/greeter-acceptance*')
    expect(ecosystem('bundler')).not_to be_empty
    expect(ignored_names(ecosystem('bundler'))).not_to include('greeterhq/greeter-acceptance*')
  end
end
