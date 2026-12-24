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
  let(:module_sha) { '2ea83eaebbbd528d61875803761bb2b8db5983e8' }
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

  # key = value lines of a partial backend config file.
  def hcl_settings(path)
    File.readlines(path).each_with_object({}) do |line, settings|
      next unless (match = line.match(/\A\s*(\w+)\s*=\s*(.+?)\s*\z/))

      settings[match[1]] = match[2].delete_prefix('"').delete_suffix('"')
    end
  end

  describe 'module sources' do
    it 'composes exactly the four modules, each pinned to the v0.1.0 commit',
       requirement: 'the-terraform-root-composes-the-four-modules-for-one-environment',
       scenario: 'modules-are-pinned-to-the-v0-1-0-commit' do
      expect_root_files
      sources = blocks(tf_text, 'module').map { |_header, body| attribute(body, 'source').to_s.delete('"') }

      expect(sources).to match_array(%w[kms-key dynamodb-counter lambda-http-api observability].map do |name|
        "#{module_url}/#{name}?ref=#{module_sha}"
      end)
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
