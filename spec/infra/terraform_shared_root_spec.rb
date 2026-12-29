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
  let(:module_sha) { '6377b585b18405b632073899bdedde424a66c958' }
  let(:old_module_sha) { '2ea83eaebbbd528d61875803761bb2b8db5983e8' }
  let(:module_source) do
    'git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role' \
      '?ref=${local.module_ref}'
  end
  let(:module_labels) { %w[cd_prod_role cd_stage_role slo_report_role drift_role plan_role] }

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

  # --- module_ref (adopt-infra-modules-v0-2-0 design.md D1, D9) ------------------
  # The helpers take the text as an argument and return the list of problems.
  # None of them raises for an empty text, a module with no source or a locals
  # block with no module_ref.
  SHARED_MODULE_REF_ASSIGNMENT = /^[ \t]*module_ref[ \t]*=[ \t]*(.*?)[ \t]*$/

  # The index where a comment starts in a line: # or //, outside a string.
  def comment_start(line)
    in_string = false
    escaped = false
    line.each_char.with_index do |char, index|
      if in_string
        in_string = false if char == '"' && !escaped
        escaped = char == '\\' && !escaped
      elsif char == '"'
        in_string = true
      elsif char == '#' || line[index, 2] == '//'
        return index
      end
    end
    nil
  end

  def code_without_comments(text)
    text.lines.map { |line| line.chomp.then { |code| code[0, comment_start(code) || code.length] } }.join("\n")
  end

  def module_source_problem(label, source)
    return %(module "#{label}" has no source) if source.nil?
    return nil if source == module_source

    %(module "#{label}": source is "#{source}", expected "#{module_source}")
  end

  def module_label_problems(labels)
    missing = module_labels - labels
    surplus = labels.tally.flat_map { |label, count| [label] * (count - (module_labels.include?(label) ? 1 : 0)) }
    missing.map { |label| %(no module block "#{label}") } +
      surplus.map { |label| %(unexpected module block "#{label}", not one of the five or a second one) }
  end

  def module_block_problems(code)
    modules = blocks(code, 'module').map do |header, body|
      [header[/module\s+"([^"]*)"/, 1].to_s, attribute(body, 'source')&.delete('"')]
    end
    modules.filter_map { |label, source| module_source_problem(label, source) } +
      module_label_problems(modules.map(&:first))
  end

  def module_ref_value_problem(raw)
    return %(module_ref is #{raw.inspect}, not a string literal) unless raw.match?(/\A"[^"]*"\z/)

    value = raw.delete('"')
    value == module_sha ? nil : %(module_ref is "#{value}", expected "#{module_sha}")
  end

  def module_ref_assignment_problems(code)
    values = code.scan(SHARED_MODULE_REF_ASSIGNMENT).flatten
    in_locals = blocks(code, 'locals').sum { |_header, body| body.scan(SHARED_MODULE_REF_ASSIGNMENT).size }
    problems = []
    problems << 'there is no assignment of module_ref' if values.empty?
    problems << "there are #{values.size} assignments of module_ref, expected one" if values.size > 1
    problems << 'module_ref is assigned outside a locals block' if values.size == 1 && in_locals.zero?
    problems + values.filter_map { |raw| module_ref_value_problem(raw) }
  end

  def module_ref_problems(text)
    code = code_without_comments(text)
    module_block_problems(code) + module_ref_assignment_problems(code)
  end

  # The scenario keeps its adopt-shared-roles heading; detect-drift adds
  # drift_role and plan-on-pull-request adds plan_role, so there are five
  # module blocks.
  it 'composes the five roles with the pinned github-oidc-role module and the service root constraints',
     requirement: 'the-shared-root-adopts-the-github-oidc-roles-by-import',
     scenario: 'all-three-roles-use-the-pinned-module' do
    expect_root_files
    expect(module_ref_problems(tf_text)).to eq([])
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

  # The module_ref failure path: each example changes one thing in a fresh copy
  # of the expected text. They carry no tag, because they verify no scenario.
  describe 'the module_ref failure path, on text copies' do
    let(:expected_text) do
      modules = module_labels.map do |label|
        "module \"#{label}\" {\n  source = \"#{module_source}\"\n  role_name = var.#{label}_name\n}\n"
      end
      <<~HCL + modules.join("\n")
        # module_ref names the module version once.
        // module_ref = "#{old_module_sha}"
        # module_ref = "#{old_module_sha}"
        locals {
          module_ref = "#{module_sha}" # v0.2.0
        }

      HCL
    end

    def swapped(text, from, to)
      raise ArgumentError, "#{from.inspect} is not found once" unless text.scan(from).size == 1

      text.sub(from) { to }
    end

    def assignment_line = %(  module_ref = "#{module_sha}" # v0.2.0)

    def with_assignment(value) = swapped(expected_text, assignment_line, "  module_ref = #{value}")

    it 'reports nothing for the expected text, with comments that hold module_ref and a trailing comment' do
      expect(module_ref_problems(expected_text)).to eq([])
      trailing = swapped(expected_text, '# v0.2.0', '// v0.2.0')
      expect(module_ref_problems(trailing)).to eq([])
    end

    it 'does not raise for an empty text, and reports what is missing' do
      problems = module_ref_problems('')

      expect(problems).to include('there is no assignment of module_ref')
      expect(problems).to include(a_string_including('"cd_prod_role"'), a_string_including('"plan_role"'))
    end

    it 'does not raise for a module with no source, and names the module' do
      text = swapped(expected_text, %(module "drift_role" {\n  source = "#{module_source}"\n),
%(module "drift_role" {\n))

      expect(module_ref_problems(text)).to include('module "drift_role" has no source')
    end

    it 'reports a locals block with no module_ref' do
      text = with_assignment('1').sub('module_ref = 1', 'other = 1')

      expect(module_ref_problems(text)).to contain_exactly('there is no assignment of module_ref')
    end

    it 'reports a commented module_ref and no assignment' do
      text = swapped(expected_text, assignment_line, %(  # module_ref = "#{module_sha}"))

      expect(module_ref_problems(text)).to contain_exactly('there is no assignment of module_ref')
    end

    it 'reports a second module_ref in another locals block' do
      text = "#{expected_text}\nlocals {\n  module_ref = \"#{module_sha}\"\n}\n"

      expect(module_ref_problems(text)).to contain_exactly('there are 2 assignments of module_ref, expected one')
    end

    it 'reports module_ref assigned outside a locals block' do
      text = swapped(expected_text, "locals {\n", %(variable "x" {\n))

      expect(module_ref_problems(text)).to contain_exactly('module_ref is assigned outside a locals block')
    end

    it 'reports a literal ref in one source, naming only that module' do
      literal = module_source.sub('${local.module_ref}', module_sha)
      text = swapped(expected_text, %(module "plan_role" {\n  source = "#{module_source}"),
%(module "plan_role" {\n  source = "#{literal}"))

      expect(module_ref_problems(text)).to contain_exactly(a_string_including('module "plan_role": source is'))
    end

    it 'reports a source that uses another local' do
      other = module_source.sub('module_ref', 'other')
      text = swapped(expected_text, %(module "cd_stage_role" {\n  source = "#{module_source}"),
%(module "cd_stage_role" {\n  source = "#{other}"))

      expect(module_ref_problems(text)).to contain_exactly(a_string_including('module "cd_stage_role": source is'))
    end

    it 'reports the v0.1.0 commit as the value' do
      expect(module_ref_problems(with_assignment(%("#{old_module_sha}"))))
        .to contain_exactly(%(module_ref is "#{old_module_sha}", expected "#{module_sha}"))
    end

    it 'reports a short value, an upper-case value and a value that is wrong in one character' do
      one_off = "#{module_sha[0...-1]}#{module_sha[-1] == '8' ? '9' : '8'}"
      [module_sha[0...-1], module_sha.upcase, one_off].each do |value|
        expect(module_ref_problems(with_assignment(%("#{value}"))))
          .to contain_exactly(%(module_ref is "#{value}", expected "#{module_sha}"))
      end
    end

    it 'reports a value that is not a string literal' do
      expect(module_ref_problems(with_assignment('var.module_ref')))
        .to contain_exactly('module_ref is "var.module_ref", not a string literal')
    end

    it 'reports a sixth module block' do
      text = "#{expected_text}\nmodule \"extra_role\" {\n  source = \"#{module_source}\"\n}\n"

      expect(module_ref_problems(text)).to contain_exactly(a_string_including('unexpected module block "extra_role"'))
    end
  end
end
