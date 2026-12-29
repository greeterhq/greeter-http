# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'yaml'

# Red tests for the adopt-terraform change (capabilities: terraform-stack and
# terraform-cutover). Static checks of the Terraform root in
# infra/terraform/greeter-http: the files are read as text, so nothing here
# needs Terraform or AWS. Every example first checks that the files exist, so
# none of them passes on a missing root.
RSpec.describe 'Terraform root infra/terraform/greeter-http' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:tf_root) { File.join(repo_root, 'infra', 'terraform', 'greeter-http') }
  let(:tf_files) { Dir[File.join(tf_root, '*.tf')] }
  let(:tf_text) { tf_files.map { |path| File.read(path) }.join("\n") }
  let(:module_sha) { '6377b585b18405b632073899bdedde424a66c958' }
  let(:old_module_sha) { '2ea83eaebbbd528d61875803761bb2b8db5983e8' }
  let(:module_names) { %w[kms-key dynamodb-counter lambda-http-api observability] }
  let(:module_url) { 'git::https://github.com/greeterhq/greeter-infra-modules.git//modules' }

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

  # The text without comment lines: both providers.tf comments contain the word
  # default_tags, and only a line that opens a block counts.
  def without_comments(text)
    text.lines.grep_v(/\A\s*#/).join
  end

  # The [opening line, body] of every block opened by a line "<name> ... {", at
  # any indentation, found in the text without comments.
  def nested_blocks(text, name)
    code = without_comments(text)
    found = []
    code.scan(/^[ \t]*#{name}(?!\w)[^{\n]*\{/) do
      opening = Regexp.last_match[0].strip
      start = Regexp.last_match.end(0)
      depth = 1
      index = start
      while depth.positive? && index < code.length
        depth += 1 if code[index] == '{'
        depth -= 1 if code[index] == '}'
        index += 1
      end
      found << [opening, code[start...(index - 1)]]
    end
    found
  end

  # Problems with the default tags of the provider "aws" in the greeter-http
  # root's text (default-tags design.md D3): one provider "aws" block, one
  # default_tags block in it, and tags = local.default_tags read from inside
  # that block.
  def default_tags_problems(text)
    providers = nested_blocks(text, 'provider\s+"aws"')
    default_tags = providers.flat_map { |_opening, body| nested_blocks(body, 'default_tags') }
    problems = []
    problems << %(expected exactly one provider "aws" block, found #{providers.size}) unless providers.size == 1
    unless default_tags.size == 1
      problems << %(expected exactly one default_tags block in provider "aws", found #{default_tags.size})
    end
    default_tags.map(&:last).each do |body|
      tags = attribute(body, 'tags')
      unless tags == 'local.default_tags'
        problems << "tags of default_tags is #{tags.inspect}, expected local.default_tags"
      end
    end
    problems
  end

  # Problems with default tags in the shared root's text: any provider block
  # that has a default_tags block.
  def shared_default_tags_problems(text)
    nested_blocks(text, 'provider\s+"[^"]+"').filter_map do |opening, body|
      %(#{opening.delete_suffix('{').strip} has a default_tags block) if nested_blocks(body, 'default_tags').any?
    end
  end

  # --- module_ref (adopt-infra-modules-v0-2-0 design.md D1, D9) ------------------
  # The helpers take the text as an argument and return the list of problems,
  # so the tagged example runs them on the real files and the failure path on
  # copies. None of them raises for an empty text, a module with no source or a
  # locals block with no module_ref.
  MODULE_REF_ASSIGNMENT = /^[ \t]*module_ref[ \t]*=[ \t]*(.*?)[ \t]*$/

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

    name = source[%r{//modules/([\w-]+)}, 1]
    return nil if name && source == "#{module_url}/#{name}?ref=${local.module_ref}"

    %(module "#{label}": source is "#{source}", expected "#{module_url}/<name>?ref=${local.module_ref}")
  end

  def module_name_problems(names)
    missing = module_names - names
    surplus = names.tally.flat_map { |name, count| [name] * (count - (module_names.include?(name) ? 1 : 0)) }
    missing.map { |name| %(no module block has the module "#{name}") } +
      surplus.map { |name| %(unexpected module block for "#{name}", not one of the four or a second one) }
  end

  def module_block_problems(code)
    modules = blocks(code, 'module').map do |header, body|
      [header[/module\s+"([^"]*)"/, 1].to_s, attribute(body, 'source')&.delete('"')]
    end
    names = modules.filter_map { |_label, source| source.to_s[%r{//modules/([\w-]+)}, 1] }
    modules.filter_map { |label, source| module_source_problem(label, source) } + module_name_problems(names)
  end

  def module_ref_value_problem(raw)
    return %(module_ref is #{raw.inspect}, not a string literal) unless raw.match?(/\A"[^"]*"\z/)

    value = raw.delete('"')
    value == module_sha ? nil : %(module_ref is "#{value}", expected "#{module_sha}")
  end

  def module_ref_assignment_problems(code)
    values = code.scan(MODULE_REF_ASSIGNMENT).flatten
    in_locals = blocks(code, 'locals').sum { |_header, body| body.scan(MODULE_REF_ASSIGNMENT).size }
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

  # key = value lines of a partial backend config file.
  def hcl_settings(path)
    File.readlines(path).each_with_object({}) do |line, settings|
      next unless (match = line.match(/\A\s*(\w+)\s*=\s*(.+?)\s*\z/))

      settings[match[1]] = match[2].delete_prefix('"').delete_suffix('"')
    end
  end

  describe 'module sources' do
    it 'composes exactly the four modules, each source ending in the module_ref local, set to the v0.2.0 commit',
       requirement: 'the-terraform-root-composes-the-four-modules-for-one-environment',
       scenario: 'modules-are-pinned-to-the-v0-1-0-commit' do
      expect_root_files

      expect(module_ref_problems(tf_text)).to eq([])
    end

    it 'requires Terraform ~> 1.17 and the modules provider ranges',
       requirement: 'the-terraform-root-composes-the-four-modules-for-one-environment',
       scenario: 'terraform-and-provider-versions-are-constrained' do
      expect_root_files
      terraform = blocks(tf_text, 'terraform').map(&:last).join("\n")

      expect(attribute(terraform, 'required_version')).to eq('"~> 1.17"')
      { 'aws' => '>= 6\.0, < 7\.0', 'archive' => '>= 2\.4, < 3\.0' }.each do |name, range|
        provider = %r{#{name}\s*=\s*\{\s*source\s*=\s*"hashicorp/#{name}"\s*version\s*=\s*"#{range}"\s*\}}m
        expect(terraform).to match(provider), "hashicorp/#{name} is not constrained to #{range.delete('\\')}"
      end
    end

    it 'locks aws and archive with hashes for two platforms and inits read-only',
       requirement: 'the-terraform-root-composes-the-four-modules-for-one-environment',
       scenario: 'the-lock-file-covers-both-platforms' do
      lock_path = File.join(tf_root, '.terraform.lock.hcl')
      expect(File.exist?(lock_path)).to be(true), 'infra/terraform/greeter-http/.terraform.lock.hcl is missing'
      lock = File.read(lock_path)
      ranges = { 'aws' => ['6.0', '7.0'], 'archive' => ['2.4', '3.0'] }

      ranges.each do |name, (low, high)|
        body = blocks(lock, 'provider').find do |header, _body|
          header.include?(%("registry.terraform.io/hashicorp/#{name}"))
        end&.last
        expect(body).not_to be_nil, "the lock file does not lock hashicorp/#{name}"
        version = Gem::Version.new(attribute(body, 'version').delete('"'))
        expect(version).to be >= Gem::Version.new(low)
        expect(version).to be < Gem::Version.new(high)
        expect(body.scan(/"h1:[^"]+"/).size).to be >= 2, "hashicorp/#{name} has fewer than two h1: hashes"
      end

      tf_check = File.join(repo_root, 'bin', 'tf-check')
      expect(File.exist?(tf_check)).to be(true), 'bin/tf-check is missing'
      expect(File.read(tf_check)).to include('-lockfile=readonly')
      ci_inits = File.read(File.join(repo_root, '.github', 'workflows', 'ci.yml')).scan(/terraform\b.*\binit\b.*$/)
      expect(ci_inits).to all(include('-lockfile=readonly'))
    end
  end

  # The module_ref failure path: each example changes one thing in a fresh copy
  # of the expected text. They carry no tag, because they verify no scenario.
  describe 'the module_ref failure path, on text copies' do
    let(:expected_text) do
      <<~HCL
        # module_ref names the module version once.
        // module_ref = "#{old_module_sha}"
        # module_ref = "#{old_module_sha}"
        locals {
          module_ref = "#{module_sha}" # v0.2.0
        }

        module "kms_key" {
          source = "#{module_url}/kms-key?ref=${local.module_ref}"
          region = var.region
        }

        module "counter" {
          source = "#{module_url}/dynamodb-counter?ref=${local.module_ref}" // the table
        }

        module "api" {
          source = "#{module_url}/lambda-http-api?ref=${local.module_ref}"
        }

        module "observability" {
          source = "#{module_url}/observability?ref=${local.module_ref}"
        }
      HCL
    end

    def swapped(text, from, to)
      raise ArgumentError, "#{from.inspect} is not found once" unless text.scan(from).size == 1

      text.sub(from) { to }
    end

    def assignment(value) = %(  module_ref = #{value})

    def with_assignment(value)
      swapped(expected_text, %(  module_ref = "#{module_sha}" # v0.2.0), assignment(value))
    end

    it 'reports nothing for the expected text, with comments that hold module_ref and a trailing comment' do
      expect(module_ref_problems(expected_text)).to eq([])
    end

    it 'does not raise for an empty text, and reports what is missing' do
      problems = module_ref_problems('')

      expect(problems).to include('there is no assignment of module_ref')
      expect(problems).to include(a_string_including('"kms-key"'), a_string_including('"observability"'))
    end

    it 'does not raise for a module with no source, and names the module' do
      text = swapped(expected_text, %(  source = "#{module_url}/lambda-http-api?ref=${local.module_ref}"\n), '')

      expect(module_ref_problems(text)).to include('module "api" has no source')
    end

    it 'reports a locals block with no module_ref' do
      text = swapped(expected_text, %(  module_ref = "#{module_sha}" # v0.2.0), '  other = 1')

      expect(module_ref_problems(text)).to contain_exactly('there is no assignment of module_ref')
    end

    it 'reports a commented module_ref and no assignment' do
      text = swapped(expected_text, %(  module_ref = "#{module_sha}" # v0.2.0), %(  # module_ref = "#{module_sha}"))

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
      text = swapped(expected_text, 'kms-key?ref=${local.module_ref}', "kms-key?ref=#{module_sha}")

      expect(module_ref_problems(text)).to contain_exactly(a_string_including('module "kms_key": source is'))
    end

    it 'reports a source that uses another local' do
      text = swapped(expected_text, 'observability?ref=${local.module_ref}', 'observability?ref=${local.other}')

      expect(module_ref_problems(text)).to contain_exactly(a_string_including('module "observability": source is'))
    end

    it 'reports the v0.1.0 commit as the value' do
      text = with_assignment(%("#{old_module_sha}"))

      expect(module_ref_problems(text))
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

    it 'reports a fifth module block' do
      text = "#{expected_text}\nmodule \"again\" {\n  source = \"#{module_url}/kms-key?ref=${local.module_ref}\"\n}\n"

      expect(module_ref_problems(text))
        .to contain_exactly(a_string_including('unexpected module block for "kms-key"'))
    end

    it 'reports a module outside the four' do
      text = "#{expected_text}\nmodule \"x\" {\n  source = \"#{module_url}/other?ref=${local.module_ref}\"\n}\n"

      expect(module_ref_problems(text)).to contain_exactly(a_string_including('unexpected module block for "other"'))
    end
  end

  describe 'state backend' do
    let(:stage_hcl) { File.join(tf_root, 'backend', 'stage.hcl') }
    let(:prod_hcl) { File.join(tf_root, 'backend', 'prod.hcl') }

    it 'declares an empty s3 backend and one state key per environment',
       requirement: 'state-is-kept-in-s3-with-lock-files',
       scenario: 'each-environment-has-its-own-state-key' do
      expect_root_files
      expect(tf_text).to match(/backend\s+"s3"\s*\{\s*\}/)
      [stage_hcl, prod_hcl].each { |path| expect(File.exist?(path)).to be(true), "#{path} is missing" }

      stage = hcl_settings(stage_hcl)
      prod = hcl_settings(prod_hcl)
      expect([stage, prod]).to all(include('bucket' => 'greeterhq-tfstate-757721680185-eu-west-2',
                                           'region' => 'eu-west-2', 'encrypt' => 'true'))
      expect(stage['key']).to eq('greeter-http/stage.tfstate')
      expect(prod['key']).to eq('greeter-http/prod.tfstate')
    end

    it 'locks with the S3 lock file and no DynamoDB table',
       requirement: 'state-is-kept-in-s3-with-lock-files',
       scenario: 'locking-uses-the-s3-lock-file' do
      [stage_hcl, prod_hcl].each do |path|
        expect(File.exist?(path)).to be(true), "#{path} is missing"
        settings = hcl_settings(path)
        expect(settings['use_lockfile']).to eq('true')
        expect(settings).not_to have_key('dynamodb_table')
      end
    end
  end

  it 'builds every import id from root variables only',
     requirement: 'every-live-resource-is-adopted-by-exactly-one-import-block',
     scenario: 'import-ids-are-not-written-in-the-configuration' do
    imports_path = File.join(tf_root, 'imports.tf')
    expect(File.exist?(imports_path)).to be(true), 'infra/terraform/greeter-http/imports.tf is missing'
    ids = blocks(File.read(imports_path), 'import').map { |_header, body| attribute(body, 'id') }

    expect(ids).not_to be_empty
    variable = /var\.\w+(?:\[\d+\])?/
    literal = ids.grep_v(%r{\A(?:#{variable}|"(?:\$\{#{variable}\}|[:/])+")\z})
    expect(literal).to eq([]), "import ids not built only from root variables: #{literal}"
  end

  it 'passes var.lambda_zip and its filebase64sha256 to the function',
     requirement: 'the-lambda-package-is-built-from-the-release-artifact',
     scenario: 'the-root-hashes-the-given-package' do
    expect_root_files
    api = blocks(tf_text, 'module').find { |header, _body| header.include?('"api"') }
    expect(api).not_to be_nil, 'the root has no module "api"'

    expect(attribute(api.last, 'filename')).to eq('var.lambda_zip')
    expect(attribute(api.last, 'source_code_hash')).to eq('filebase64sha256(var.lambda_zip)')
  end

  # Red test for the retire-template-requirements change (capability:
  # slo-definitions). No Terraform test can see a module's inputs, so the
  # module block is read as text (design.md D4).
  it 'passes the eight SLO inputs to the observability module from local.slo_alarm_inputs',
     requirement: 'the-root-s-slo-alarm-inputs-match-docs-slos-yaml',
     scenario: 'the-root-passes-the-slo-inputs-to-the-observability-module' do
    expect_root_files
    observability = blocks(tf_text, 'module').find { |header, _body| header.include?('"observability"') }
    expect(observability).not_to be_nil, 'the root has no module "observability"'

    %w[error_budget fast_burn_rate slow_burn_rate fast_burn_long_period fast_burn_short_period
       slow_burn_long_period slow_burn_short_period latency_p95_threshold_ms].each do |input|
      expected = "local.slo_alarm_inputs.#{input}"
      expect(attribute(observability.last, input))
        .to eq(expected), "module.observability must set #{input} = #{expected}"
    end
    expect(attribute(observability.last, 'http_5xx_threshold')).to be_nil,
'module.observability sets http_5xx_threshold'
  end

  # Red tests for the default-tags change (capability: terraform-stack). The
  # helpers take the text as an argument and return the list of problems, so the
  # tagged examples run them on the real files and the failure path on copies.
  describe 'default tags' do
    let(:shared_root) { File.join(repo_root, 'infra', 'terraform', 'shared') }
    let(:shared_text) { Dir[File.join(shared_root, '*.tf')].map { |path| File.read(path) }.join("\n") }
    let(:expected_text) do
      <<~HCL
        locals {
          default_tags = {
            Service     = "greeter-http"
            Environment = var.environment
          }
        }

        provider "aws" {
          region              = var.region
          allowed_account_ids = [var.account_id]

          default_tags {
            tags = local.default_tags
          }
        }
      HCL
    end

    it 'has one aws provider with one default_tags block that uses local.default_tags',
       requirement: 'every-taggable-resource-carries-the-service-and-environment-tags',
       scenario: 'the-provider-applies-the-default-tags' do
      expect_root_files

      expect(default_tags_problems(tf_text)).to eq([])
    end

    it 'has no default_tags block in a provider block of the shared root',
       requirement: 'every-taggable-resource-carries-the-service-and-environment-tags',
       scenario: 'the-shared-root-sets-no-default-tags' do
      expect(Dir[File.join(shared_root, '*.tf')]).not_to be_empty, "no .tf files in #{shared_root}"

      expect(shared_default_tags_problems(shared_text)).to eq([])
    end

    describe 'the default tags failure path, on text copies' do
      it 'reports nothing for the expected text, and for a comment that names default_tags' do
        expect(default_tags_problems(expected_text)).to eq([])
        expect(default_tags_problems("# default_tags { tags = {} }\n#{expected_text}")).to eq([])
        expect(shared_default_tags_problems("# default_tags {\nprovider \"aws\" {\n  region = \"x\"\n}\n")).to eq([])
      end

      it 'reports a provider without a default_tags block' do
        text = expected_text.sub(/\n\s*default_tags \{.*?\n  \}\n/m, "\n")

        expect(default_tags_problems(text))
          .to eq(['expected exactly one default_tags block in provider "aws", found 0'])
      end

      it 'reports a hard-coded map instead of local.default_tags' do
        text = expected_text.sub('tags = local.default_tags', 'tags = { Service = "greeter-http" }')

        expect(default_tags_problems(text))
          .to eq(['tags of default_tags is "{ Service = \"greeter-http\" }", expected local.default_tags'])
      end

      it 'reports a second provider "aws" block' do
        text = "#{expected_text}\nprovider \"aws\" {\n  alias  = \"other\"\n  region = \"us-east-1\"\n}\n"

        expect(default_tags_problems(text)).to eq(['expected exactly one provider "aws" block, found 2'])
      end

      it 'reports default_tags in a provider block of the shared root' do
        text = "provider \"aws\" {\n  region = var.region\n\n  default_tags {\n    tags = local.default_tags\n  }\n}\n"

        expect(shared_default_tags_problems(text)).to eq(['provider "aws" has a default_tags block'])
      end
    end
  end

  describe 'local checks' do
    # Both roots bin/tf-check covers (adopt-shared-roles design.md D7).
    let(:check_roots) { [tf_root, File.join(repo_root, 'infra', 'terraform', 'shared')] }

    it 'gives every checkov skip a reason in both roots',
       requirement: 'local-terraform-checks-run-without-aws',
       scenario: 'every-checkov-skip-has-a-reason' do
      check_roots.each do |root|
        files = Dir[File.join(root, '*.tf')]
        expect(files).not_to be_empty, "no .tf files in #{root}"
        text = files.map { |path| File.read(path) }.join("\n")
        without_reason = text.scan(/checkov:skip.*$/).grep_v(/\Acheckov:skip=[A-Z0-9_]+:\s*\S.*\z/)
        expect(without_reason).to eq([]), "checkov skips without a reason in #{root}: #{without_reason}"
      end
    end

    it 'runs every Terraform test of both roots under the mock provider with command = plan',
       requirement: 'local-terraform-checks-run-without-aws',
       scenario: 'terraform-tests-use-only-the-mock-provider' do
      tests = check_roots.flat_map do |root|
        found = Dir[File.join(root, 'tests', '*.tftest.hcl')]
        expect(found).not_to be_empty, "no Terraform tests in #{root}/tests"
        found
      end

      tests.each do |path|
        text = File.read(path)
        expect(text).to match(/^mock_provider\s+"aws"\s*\{/), "#{File.basename(path)} has no mock_provider \"aws\""
        runs = blocks(text, 'run')
        expect(runs).not_to be_empty, "#{File.basename(path)} has no run block"
        runs.each do |header, body|
          expect(attribute(body, 'command')).to eq('plan'), "#{File.basename(path)} #{header} is not command = plan"
        end
      end
    end

    it 'keeps Terraform working files out of git but not the lock file or test fixtures',
       requirement: 'local-terraform-checks-run-without-aws',
       scenario: 'local-terraform-files-stay-out-of-git' do
      patterns = File.readlines(File.join(repo_root, '.gitignore'), chomp: true).map(&:strip)
      missing = %w[.terraform/ *.tfstate *.tfstate.* *.tfplan crash.log].reject do |pattern|
        patterns.intersect?([pattern, "/#{pattern}", "**/#{pattern}"])
      end
      expect(missing).to eq([]), ".gitignore does not ignore #{missing}"

      kept = ['infra/terraform/greeter-http/.terraform.lock.hcl',
              'infra/terraform/greeter-http/tests/fixtures/lambda-package.txt',
              'infra/terraform/shared/.terraform.lock.hcl',
              'infra/terraform/shared/tests/fixtures/t4-update-function-code-on-star.json']
      kept.each do |path|
        _out, _err, status = Open3.capture3('git', 'check-ignore', '-q', '--no-index', path, chdir: repo_root)
        expect(status.exitstatus).to eq(1), "#{path} is ignored by git"
      end
    end
  end
end
