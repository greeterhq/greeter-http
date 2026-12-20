# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'

# Runs one step of .github/workflows/plan.yml sealed, as
# spec/workflows/drift_workflow_spec.rb does: unsetenv_others, PATH the
# #!/bin/sh stubs of spec/fixtures/plan/bin then /usr/bin:/bin, a temporary
# HOME and workspace, and only the step's own env with its `${{ }}` values
# replaced by what they name. The workspace holds stubs of bin/tf-plan-check
# and bin/package-lambda (spec/fixtures/plan/workspace/bin). The fake gh
# answers GET calls from files written with #gh_answer and #gh_failure, and
# records each call in FAKE_GH_CALLS and each request body in FAKE_GH_BODY.
# Nothing reaches AWS or GitHub.
module PlanStepRunner
  FAKE_BIN = File.expand_path('../fixtures/plan/bin', __dir__)
  WORKSPACE_BIN = File.expand_path('../fixtures/plan/workspace/bin', __dir__)
  HEAD_SHA = '89abcdef0123456789abcdef0123456789abcdef'
  BASE_SHA = 'fedcba9876543210fedcba9876543210fedcba98'
  ROOT_REF = '0123456789abcdef0123456789abcdef01234567'
  RELEASE_TAG = 'v0.5.35'

  DEFAULTS = {
    head_repo: 'greeterhq/greeter-http', base_repo: 'greeterhq/greeter-http', number: '42',
    head_sha: HEAD_SHA, base_sha: BASE_SHA, role_arn: 'arn:aws:iam::757721680185:role/greeter-http-plan',
    tag: RELEASE_TAG, ref: ROOT_REF, approved: 'false', token: 'fake-token',
    stage_report: '', prod_report: '', stage_planned: 'true', prod_planned: 'true',
    stage_result: 'success', prod_result: 'success'
  }.freeze

  # [pattern of a `${{ }}` expression, key of the value it gets].
  EXPRESSIONS = [
    [/head\.repo\.full_name/, :head_repo], [/base\.repo\.full_name|github\.repository\b/, :base_repo],
    [/pull_request\.number|event\.number/, :number], [/head\.sha/, :head_sha], [/base\.sha/, :base_sha],
    [/AWS_PLAN_ROLE_ARN/, :role_arn], [/release_tag/, :tag], [/root_ref/, :ref],
    [/outputs\.approved/, :approved], [/github\.token|secrets\.GITHUB_TOKEN/, :token],
    [/needs\.[\w-]*stage[\w-]*\.outputs\.report/, :stage_report],
    [/needs\.[\w-]*prod[\w-]*\.outputs\.report/, :prod_report],
    [/needs\.[\w-]*stage[\w-]*\.outputs\.planned/, :stage_planned],
    [/needs\.[\w-]*prod[\w-]*\.outputs\.planned/, :prod_planned],
    [/needs\.[\w-]*stage[\w-]*\.result/, :stage_result], [/needs\.[\w-]*prod[\w-]*\.result/, :prod_result]
  ].freeze

  def resolve(value, values)
    return value.to_s unless value.to_s.include?('${{')

    rule = EXPRESSIONS.find { |pattern, _key| value.to_s.match?(pattern) }
    rule ? values.fetch(rule.last).to_s : 'placeholder'
  end

  def sealed_env(step, dir, values)
    env = (step['env'] || {}).to_h { |key, value| [key.to_s, resolve(value, values)] }
    leaked = env.keys.grep(/\A(AWS_(?!PLAN_ROLE_ARN\z)|(HTTPS?|ALL|NO)_PROXY\z)/i)
    expect(leaked).to eq([]), "the step's own env sets #{leaked}"
    env.merge(base_env(dir))
  end

  def base_env(dir)
    { 'PATH' => "#{FAKE_BIN}:/usr/bin:/bin", 'HOME' => dir, 'GITHUB_WORKSPACE' => dir,
      'GITHUB_REPOSITORY' => 'greeterhq/greeter-http', 'GITHUB_OUTPUT' => File.join(dir, 'github_output'),
      'GITHUB_STEP_SUMMARY' => File.join(dir, 'summary.md'), 'FAKE_TOOL_LOG' => File.join(dir, 'tools.log'),
      'FAKE_GH_DIR' => File.join(dir, 'gh'), 'FAKE_GH_CALLS' => File.join(dir, 'gh_calls'),
      'FAKE_GH_BODY' => File.join(dir, 'gh_body') }
  end

  # Runs the step's run body in bash -eo pipefail, as GitHub does. setup is
  # called with the workspace before the run, to write files and gh answers.
  def run_step(step, values: {}, fakes: {}, setup: nil)
    expect(step).not_to be_nil, 'no step to run'
    Dir.mktmpdir do |dir|
      prepare_workspace(dir)
      setup&.call(dir)
      env = sealed_env(step, dir, DEFAULTS.merge(values)).merge(fakes)
      out, status = Open3.capture2e(env, '/bin/bash', '-e', '-o', 'pipefail', '-c', step['run'].to_s,
                                    chdir: dir, unsetenv_others: true)
      collect(dir).merge(exit: status.exitstatus, output: out.dup.force_encoding('UTF-8'), dir: dir)
    end
  end

  def prepare_workspace(dir)
    %w[tmp gh bin].each { |name| FileUtils.mkdir_p(File.join(dir, name)) }
    %w[github_output summary.md tools.log gh_calls gh_body].each { |name| File.write(File.join(dir, name), '') }
    Dir[File.join(WORKSPACE_BIN, '*')].each do |stub|
      target = File.join(dir, 'bin', File.basename(stub))
      FileUtils.cp(stub, target)
      File.chmod(0o755, target)
    end
  end

  def collect(dir)
    read = lambda do |name|
      path = File.join(dir, name)
      File.exist?(path) ? File.read(path, encoding: 'UTF-8') : ''
    end
    { log: read.call('tools.log'), gh_calls: read.call('gh_calls'), gh_body: read.call('gh_body'),
      github_output: read.call('github_output'), summary: read.call('summary.md'),
      plan_text: read.call('tmp/plan-stage.txt'), plan_json: read.call('tmp/plan-stage.json') }
  end

  def gh_answer(dir, path, body)
    file = File.join(dir, 'gh', "#{path}.json")
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, body.is_a?(String) ? body : JSON.generate(body))
  end

  def gh_failure(dir, path)
    file = File.join(dir, 'gh', "#{path}.fail")
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, '')
  end

  # key=value lines of a GITHUB_OUTPUT file.
  def outputs(text) = text.lines.filter_map { |line| line.chomp.split('=', 2) if line.include?('=') }.to_h

  # The non-empty lines of a summary.
  def summary_lines(result) = result[:summary].lines.map(&:strip).reject(&:empty?)

  # "METHOD PATH" of every gh call that writes.
  def gh_writes(result) = result[:gh_calls].lines.map(&:chomp).grep(/\A(?:POST|PATCH|PUT|DELETE) /)
end
