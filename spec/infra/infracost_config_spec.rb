# frozen_string_literal: true

require 'spec_helper'
require 'yaml'
require_relative '../support/cost_checks'

# Red tests for the cost-on-pull-request change (capability:
# cost-on-pull-request), requirement r4 of tasks.md group 1.
#
# Reads infracost.yml at the repository root. Infracost version 0.3 ignores a
# misspelled nested key without an error, so the spelling is pinned here
# (design.md, "Workflow outline"). Nothing here reaches AWS or GitHub.
RSpec.describe 'infracost.yml' do
  include CostChecks

  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:config_path) { File.join(repo_root, 'infracost.yml') }

  # Stops the example with one clean failure, also inside :aggregate_failures.
  def config_text
    message = 'infracost.yml is missing from the repository root'
    raise RSpec::Expectations::ExpectationNotMetError, message unless File.exist?(config_path)

    File.read(config_path)
  end

  def project(name, file, block: 'terraform', key: 'var_files')
    <<~YAML.gsub(/^/, '  ')
      - name: #{name}
        path: infra/terraform/greeter-http
        type: terraform
        #{block}:
          #{key}:
            - #{file}
    YAML
  end

  def fixture(**options)
    "version: \"0.3\"\nprojects:\n#{project('greeter-http-stage', 'stage.tfvars', **options)}" \
      "#{project('greeter-http-prod', 'prod.tfvars', **options)}"
  end

  it 'lists exactly the stage and prod projects of the greeter-http root, each with its own tfvars file',
     :aggregate_failures,
     requirement: 'infracost-yml-lists-exactly-the-stage-and-prod-projects',
     scenario: 'the-file-lists-the-two-projects' do
    data = YAML.safe_load(config_text, aliases: false)
    stage, prod = data['projects']

    expect(data.keys.sort).to eq(%w[projects version])
    expect(data['version']).to eq('0.3')
    expect(data['projects'].size).to eq(2)
    expect(stage).to include('name' => 'greeter-http-stage', 'path' => 'infra/terraform/greeter-http',
                             'type' => 'terraform', 'terraform' => { 'var_files' => ['stage.tfvars'] })
    expect(prod).to include('name' => 'greeter-http-prod', 'path' => 'infra/terraform/greeter-http',
                            'type' => 'terraform', 'terraform' => { 'var_files' => ['prod.tfvars'] })
  end

  it 'accepts the file and rejects a misspelled block, a misspelled key and a flat 0.2 key',
     :aggregate_failures,
     requirement: 'infracost-yml-lists-exactly-the-stage-and-prod-projects',
     scenario: 'nested-keys-are-spelled-as-infracost-reads-them' do
    expect(infracost_problems(YAML.safe_load(config_text, aliases: false))).to eq([])
    expect(infracost_problems(YAML.safe_load(fixture, aliases: false))).to eq([])

    [fixture(block: 'terrafrom'), fixture(key: 'var_file'),
     fixture(block: 'terraform_var_files', key: 'x')].each do |text|
      expect(infracost_problems(YAML.safe_load(text, aliases: false))).not_to eq([])
    end
  end

  it 'has its tfvars files, no other Infracost config file and no mention of the shared root',
     :aggregate_failures,
     requirement: 'infracost-yml-lists-exactly-the-stage-and-prod-projects',
     scenario: 'nothing-else-is-costed' do
    text = config_text
    data = YAML.safe_load(text, aliases: false)
    files = data['projects'].flat_map { |entry| entry.dig('terraform', 'var_files') }

    expect(files).to eq(%w[stage.tfvars prod.tfvars])
    files.each { |file| expect(File.exist?(File.join(repo_root, 'infra/terraform/greeter-http', file))).to be(true) }
    %w[infracost.yml.tmpl infracost.yaml infracost.yaml.tmpl].each do |name|
      expect(File.exist?(File.join(repo_root, name))).to be(false), "#{name} must not exist"
    end
    expect(text).not_to include('infra/terraform/shared')
  end
end
