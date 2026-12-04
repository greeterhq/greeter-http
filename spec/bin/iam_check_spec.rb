# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Red tests for the add-opentelemetry change (capability: request-telemetry).
#
# bin/iam-check reads ../infra/template.yaml relative to its own location, so
# each example copies the script next to a template built from the real one with
# one extra policy document inserted before the function's Events block.
RSpec.describe 'bin/iam-check' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:real_template) { File.read(File.join(root, 'infra/template.yaml')) }

  let(:xray_actions) { %w[xray:PutTraceSegments xray:PutSpans xray:PutSpansForIndexing] }

  def policy_document(actions:, resource:)
    lines = ["        - Version: '2012-10-17'", '          Statement:', '            - Effect: Allow',
             '              Action:']
    lines += actions.map { |action| "                - #{action}" }
    lines << "              Resource: #{resource}"
    lines.join("\n")
  end

  def template_with(document)
    real_template.sub(/^      Events:\s*$/) { "#{document}\n      Events:" }
  end

  def run_iam_check(template_text)
    Dir.mktmpdir('iam-check') do |dir|
      FileUtils.mkdir_p(File.join(dir, 'bin'))
      FileUtils.mkdir_p(File.join(dir, 'infra'))
      FileUtils.cp(File.join(root, 'bin/iam-check'), File.join(dir, 'bin/iam-check'))
      File.write(File.join(dir, 'infra/template.yaml'), template_text)
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, File.join(dir, 'bin/iam-check'))
      { exit: status.exitstatus, output: stdout + stderr }
    end
  end

  it 'accepts the X-Ray statement: exactly the three actions on Resource *',
     requirement: 'the-function-role-gains-only-the-x-ray-write-statement',
     scenario: 'iam-check-accepts-the-x-ray-statement' do
    result = run_iam_check(template_with(policy_document(actions: xray_actions, resource: "'*'")))

    expect(result[:exit]).to eq(0), result[:output]
  end

  it 'rejects any other statement with Resource *',
     requirement: 'the-function-role-gains-only-the-x-ray-write-statement',
     scenario: 'iam-check-rejects-any-other-wildcard-resource' do
    document = policy_document(actions: ['dynamodb:GetItem'], resource: "'*'")
    result = run_iam_check(template_with(document))

    expect(result[:exit]).to eq(1)
    expect(result[:output]).to include('dynamodb:GetItem').or include("'*'")
  end

  it 'rejects the X-Ray statement when it has a fourth action',
     requirement: 'the-function-role-gains-only-the-x-ray-write-statement',
     scenario: 'iam-check-rejects-the-x-ray-statement-with-an-extra-action' do
    document = policy_document(actions: xray_actions + ['xray:GetSamplingRules'], resource: "'*'")
    result = run_iam_check(template_with(document))

    expect(result[:exit]).to eq(1)
    expect(result[:output]).to include('xray:GetSamplingRules')
  end

  it 'still passes on the template as it is checked in today' do
    result = run_iam_check(real_template)

    expect(result[:exit]).to eq(0), result[:output]
  end
end
