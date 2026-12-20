# frozen_string_literal: true

require 'spec_helper'
require 'json'

# Red tests for the adopt-shared-roles change (capability: shared-iam-roles).
# Static checks of the Terraform root in infra/terraform/shared (design.md D1,
# D2, D3): the files are read as text, so nothing here needs Terraform or AWS.
# Every example first checks that the files exist, so none of them passes on a
# missing root.
RSpec.describe 'Terraform root infra/terraform/shared' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:tf_root) { File.join(repo_root, 'infra', 'terraform', 'shared') }
  let(:service_root) { File.join(repo_root, 'infra', 'terraform', 'greeter-http') }
  let(:tf_files) { Dir[File.join(tf_root, '*.tf')] }
  let(:tf_text) { tf_files.map { |path| File.read(path) }.join("\n") }
  let(:tfvars_path) { File.join(tf_root, 'shared.tfvars') }
  let(:module_source) do
    'git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role' \
      '?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8'
  end

  def inventory(name)
    JSON.parse(File.read(File.join(repo_root, 'infra', 'terraform', 'inventory', "#{name}.json")))
  end

  def expect_root_files
    expect(tf_files).not_to be_empty, "no .tf files in #{tf_root}"
  end

  # The body of every top-level block "<type> ... {" up to its matching "}".
  def blocks(text, type)
    found = []
    text.scan(/^#{type}\b[^{\n]*\{/) do
      start = Regexp.last_match.end(0)
      depth = 1
      index = start
      while depth.positive? && index < text.length
        depth += 1 if text[index] == '{'
        depth -= 1 if text[index] == '}'
        index += 1
      end
      found << [Regexp.last_match[0], text[start...(index - 1)]]
    end
    found
  end

  def attribute(body, name)
    body[/^\s*#{name}\s*=\s*(.+?)\s*$/, 1]
  end

  # key = value lines of a partial backend config file.
  def hcl_settings(path)
    File.readlines(path).each_with_object({}) do |line, settings|
      next unless (match = line.match(/\A\s*(\w+)\s*=\s*(.+?)\s*\z/))

      settings[match[1]] = match[2].delete_prefix('"').delete_suffix('"')
    end
  end

  # The string and list-of-string values of shared.tfvars. A list may span
  # several lines; comments are ignored.
  def tfvars
    expect(File.exist?(tfvars_path)).to be(true), 'infra/terraform/shared/shared.tfvars is missing'
    text = File.read(tfvars_path).gsub(/^\s*#.*$/, '')
    values = {}
    text.scan(/^\s*(\w+)\s*=\s*("(?:[^"\\]|\\.)*"|\[[^\]]*\]|null)/m) do |name, raw|
      values[name] = case raw
                     when 'null' then nil
                     when /\A\[/ then raw.scan(/"((?:[^"\\]|\\.)*)"/).flatten
                     else raw[1...-1]
                     end
    end
    values
  end

  # An import id expression resolved with the tfvars values: var.x, or a
  # string of ${var.x} interpolations and literal separators.
  def resolve(expression, values)
    if (name = expression[/\Avar\.(\w+)\z/, 1])
      return values.fetch(name) { raise "shared.tfvars does not set #{name}" }
    end

    expression.delete_prefix('"').delete_suffix('"').gsub(/\$\{var\.(\w+)\}/) do
      values.fetch(Regexp.last_match(1)) { raise "shared.tfvars does not set #{Regexp.last_match(1)}" }
    end
  end

  def constraints(text)
    terraform = blocks(text, 'terraform').map(&:last).join("\n")
    aws = terraform[%r{aws\s*=\s*\{\s*source\s*=\s*"hashicorp/aws"\s*version\s*=\s*("[^"]+")\s*\}}m, 1]
    [attribute(terraform, 'required_version'), aws]
  end

  # The scenario keeps its adopt-shared-roles heading; detect-drift adds
  # drift_role and plan-on-pull-request adds plan_role, so there are five
  # module blocks.
  it 'composes the five roles with the pinned github-oidc-role module and the service root constraints',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'all-three-roles-use-the-pinned-module' do
    expect_root_files
    sources = blocks(tf_text, 'module').to_h do |header, body|
      [header[/module\s+"([^"]+)"/, 1], attribute(body, 'source').to_s.delete('"')]
    end

    expect(sources).to eq('cd_prod_role' => module_source, 'cd_stage_role' => module_source,
                          'slo_report_role' => module_source, 'drift_role' => module_source,
                          'plan_role' => module_source)
    service = Dir[File.join(service_root, '*.tf')].map { |path| File.read(path) }.join("\n")
    expect(constraints(tf_text)).to eq(constraints(service))
    expect(constraints(tf_text)).to all(be_a(String))
  end

  it 'locks only the aws provider, in the service root range, with hashes for two platforms',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'all-three-roles-use-the-pinned-module' do
    lock_path = File.join(tf_root, '.terraform.lock.hcl')
    expect(File.exist?(lock_path)).to be(true), 'infra/terraform/shared/.terraform.lock.hcl is missing'
    providers = blocks(File.read(lock_path), 'provider')

    expect(providers.map { |header, _body| header[/provider\s+"([^"]+)"/, 1] })
      .to eq(['registry.terraform.io/hashicorp/aws'])
    body = providers.first.last
    version = Gem::Version.new(attribute(body, 'version').delete('"'))
    expect(version).to be >= Gem::Version.new('6.0')
    expect(version).to be < Gem::Version.new('7.0')
    expect(body.scan(/"h1:[^"]+"/).size).to be >= 2, 'hashicorp/aws has fewer than two h1: hashes'
  end

  it 'keeps its state at greeter-http/shared.tfstate with the S3 lock file',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'the-shared-state-has-its-own-key' do
    expect_root_files
    expect(tf_text).to match(/backend\s+"s3"\s*\{\s*\}/)
    hcl = File.join(tf_root, 'backend', 'shared.hcl')
    expect(File.exist?(hcl)).to be(true), 'infra/terraform/shared/backend/shared.hcl is missing'

    expect(hcl_settings(hcl)).to eq('bucket' => 'greeterhq-tfstate-757721680185-eu-west-2',
                                    'key' => 'greeter-http/shared.tfstate', 'region' => 'eu-west-2',
                                    'encrypt' => 'true', 'use_lockfile' => 'true')
  end

  it 'adopts the prod CD role, the SLO role and their policies with ids built from variables only',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'four-import-blocks-hold-the-live-ids' do
    imports_path = File.join(tf_root, 'imports.tf')
    expect(File.exist?(imports_path)).to be(true), 'infra/terraform/shared/imports.tf is missing'
    imports = blocks(File.read(imports_path), 'import').map do |_header, body|
      [attribute(body, 'to'), attribute(body, 'id')]
    end

    # cd_stage_role and drift_role are created, so neither has an import block.
    module_names = blocks(tf_text, 'module').map { |header, _body| header[/module\s+"([^"]+)"/, 1] }
    expect(module_names).to include('cd_stage_role', 'drift_role')
    expect(imports.map(&:first).grep(/\Amodule\.(cd_stage_role|drift_role)\./)).to eq([])
    expect(imports.map(&:first)).to contain_exactly(
      'module.cd_prod_role.aws_iam_role.this', 'module.cd_prod_role.aws_iam_role_policy.this',
      'module.slo_report_role.aws_iam_role.this', 'module.slo_report_role.aws_iam_role_policy.this'
    )
    variable = /var\.\w+/
    literal = imports.map(&:last).grep_v(/\A(?:#{variable}|"(?:\$\{#{variable}\}|:)+")\z/)
    expect(literal).to eq([]), "import ids not built only from variables: #{literal}"

    live = inventory('shared')
    expected = {}
    { 'cd_prod_role' => 'cd_role', 'slo_report_role' => 'slo_report_role' }.each do |name, key|
      role = live.fetch(key).fetch('role').fetch('RoleName')
      policies = live.fetch(key).fetch('inline_policies').keys
      expect(policies.size).to eq(1)
      expected["module.#{name}.aws_iam_role.this"] = role
      expected["module.#{name}.aws_iam_role_policy.this"] = "#{role}:#{policies.first}"
    end
    values = tfvars
    expect(imports.to_h { |to, id| [to, resolve(id, values)] }).to eq(expected)
  end

  # Path and maximum session duration are not root variables, so a Terraform
  # test cannot check them. The live roles have / and 3600, and main.tf sets
  # neither, so every role gets the module defaults, / and 3600; that includes
  # the drift role, which detect-drift decides has / and 3600 seconds.
  it 'gives every role path / and 3600 seconds by leaving both at the module defaults',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'role-settings-and-trust-match-the-decided-roles' do
    live = inventory('shared')
    %w[cd_role slo_report_role].each do |key|
      role = live.fetch(key).fetch('role')
      expect(role.fetch('Path')).to eq('/'), "#{key} path"
      expect(role.fetch('MaxSessionDuration')).to eq(3600), "#{key} MaxSessionDuration"
    end

    main_path = File.join(tf_root, 'main.tf')
    expect(File.exist?(main_path)).to be(true), 'infra/terraform/shared/main.tf is missing'
    expect(File.read(main_path)).not_to match(/^\s*(path|max_session_duration)\s*=/)
  end

  it 'outputs the drift role ARN from the drift_role module',
     requirement: 'the-drift-role-can-only-read-both-environments-resources-and-service-state',
     scenario: 'the-drift-role-s-arn-is-an-output' do
    outputs_path = File.join(tf_root, 'outputs.tf')
    expect(File.exist?(outputs_path)).to be(true), 'infra/terraform/shared/outputs.tf is missing'
    outputs = blocks(File.read(outputs_path), 'output').to_h do |header, body|
      [header[/output\s+"([^"]+)"/, 1], attribute(body, 'value')]
    end

    expect(outputs['drift_role_arn']).to eq('module.drift_role.role_arn')
  end

  it 'sets each function role ARN variable to the function role in its environment inventory',
     requirement: 'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more',
     scenario: 'the-function-role-variables-match-the-inventories' do
    values = tfvars

    %w[prod stage].each do |environment|
      expected = inventory("greeter-http-#{environment}").fetch('function').fetch('Role')
      expect(values["cd_#{environment}_function_role_arn"]).to eq(expected),
                                                                "cd_#{environment}_function_role_arn"
    end
  end
end
