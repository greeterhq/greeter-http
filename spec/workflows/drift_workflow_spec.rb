# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'
require 'yaml'

# Red tests for the detect-drift change (capability: drift-detection).
#
# Parses .github/workflows/drift.yml (design.md D3) and runs four of its steps:
# the role ARN check, the output check, the plan and the protection check.
# Each run is sealed as in cd_terraform_deploy_spec.rb: unsetenv_others, PATH
# the #!/bin/sh stubs of spec/fixtures/drift/bin then /usr/bin:/bin only, a
# temporary HOME, and only the step's own env with its `${{ }}` values
# replaced. Steps are found by what they run, not by id. Nothing reaches AWS
# or GitHub.
RSpec.describe 'Drift workflow' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:path) { File.join(repo_root, '.github', 'workflows', 'drift.yml') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'drift', 'bin') }
  let(:main_subject_ref) { "github.ref == 'refs/heads/main'" }
  let(:service_root) { 'infra/terraform/greeter-http' }
  let(:tag) { 'v0.5.34' }
  let(:ref) { '0123456789abcdef0123456789abcdef01234567' }
  let(:table) { 'greeter-http-stage-GreetingsTable-OIWBVGR90REH' }
  let(:marker) { 'DRIFT-VALUE-MARKER-7Q2' }

  def workflow
    expect(File.exist?(path)).to be(true), '.github/workflows/drift.yml is missing'
    YAML.safe_load_file(path, aliases: false)
  end

  def triggers(data) = data['on'] || data[true]

  def job
    data = workflow
    expect(data.fetch('jobs', {})).to have_key('drift'), 'drift.yml has no drift job'
    data.fetch('jobs').fetch('drift')
  end

  def steps = job.fetch('steps', [])

  def index_of(what, &block)
    index = steps.index(&block)
    expect(index).not_to be_nil, "the drift job has no step that #{what}"
    index
  end

  def run_index(what, pattern) = index_of(what) { |step| step['run'].to_s.match?(pattern) }
  def uses_index(what, action) = index_of(what) { |step| step['uses'].to_s.start_with?("#{action}@") }

  def credentials_index = uses_index('configures AWS credentials', 'aws-actions/configure-aws-credentials')

  def role_check_index
    index_of('checks AWS_DRIFT_ROLE_ARN') do |step|
      step['run'] && (step['env'] || {}).values.map(&:to_s).include?('${{ vars.AWS_DRIFT_ROLE_ARN }}')
    end
  end

  def outputs_index = run_index('reads the release outputs', /output -raw release_tag/)
  def plan_index = run_index('plans with -detailed-exitcode', /-detailed-exitcode/)
  def protection_index = run_index('checks deletion protection', /describe-table/)

  def condition(raw) = raw.to_s.gsub(/\$\{\{|\}\}/, '').gsub(/\s+/, ' ').strip

  # A `${{ }}` value replaced with the value the test chooses, by what it names.
  def resolve(value, values)
    return value.to_s unless value.to_s.include?('${{')

    expression = value.to_s
    return values.fetch(:environment) if expression.include?('matrix.environment')
    return values.fetch(:role_arn, 'placeholder') if expression.include?('AWS_DRIFT_ROLE_ARN')
    return values.fetch(:tag, tag) if expression.include?('release_tag')
    return values.fetch(:ref, ref) if expression.include?('root_ref')
    return values.fetch(:table, table) if expression.include?('table_name')

    'placeholder'
  end

  def step_env(step, dir, values)
    env = (step['env'] || {}).to_h { |key, value| [key.to_s, resolve(value, values)] }
    leaked = env.keys.grep(/\A(AWS_|GH_|GITHUB_TOKEN\z|(HTTPS?|ALL|NO)_PROXY\z)/i)
    expect(leaked).to eq([]), "the step's own env sets #{leaked}"
    env.merge('PATH' => "#{fake_bin}:/usr/bin:/bin", 'HOME' => dir, 'FAKE_TOOL_LOG' => File.join(dir, 'tools.log'),
              'GITHUB_OUTPUT' => File.join(dir, 'github_output'),
              'GITHUB_STEP_SUMMARY' => File.join(dir, 'summary.md'), 'GITHUB_WORKSPACE' => dir)
  end

  # The run body with the matrix environment written in, as GitHub would
  # after expanding `${{ matrix.environment }}` outside the shell (there is
  # none: values-reach-the-shell-only-through-env forbids it).
  def run_step(index, fakes: {}, values: {})
    step = steps.fetch(index)
    values = { environment: 'stage' }.merge(values)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, 'tmp'))
      %w[github_output summary.md].each { |name| File.write(File.join(dir, name), '') }
      env = step_env(step, dir, values).merge(fakes)
      out, status = Open3.capture2e(env, '/bin/bash', '-e', '-o', 'pipefail', '-c', step['run'].to_s,
                                    chdir: dir, unsetenv_others: true)
      collect(dir, values[:environment]).merge(exit: status.exitstatus, output: out)
    end
  end

  def collect(dir, environment)
    read = ->(name) { File.exist?(File.join(dir, name)) ? File.read(File.join(dir, name)) : '' }
    { log: read.call('tools.log'), github_output: read.call('github_output'), summary: read.call('summary.md'),
      plan_file: read.call("tmp/drift-#{environment}.txt") }
  end

  def release_checkout_index
    index_of('checks out root_ref into release/') do |step|
      step['uses'].to_s.start_with?('actions/checkout@') && step.dig('with', 'path') == 'release'
    end
  end

  # The text between the first pair of ``` lines of a summary, or nil.
  def fenced(summary)
    summary[/^```[^\n]*\n(.*?)^```\s*$/m, 1]
  end

  describe 'requirement: a nightly workflow plans each environment with the drift role' do
    it 'runs nightly and by hand, only on main, with id-token write and contents read and the drift role',
       requirement: 'a-nightly-workflow-plans-each-environment-with-the-drift-role',
       scenario: 'triggers-ref-and-permissions' do
      data = workflow
      on = triggers(data)

      expect(on.keys).to contain_exactly('schedule', 'workflow_dispatch')
      expect(Array(on['schedule']).size).to eq(1)
      expect(Array(on['schedule']).first).to have_key('cron')
      expect(data['permissions']).to eq({})
      expect(condition(job['if'])).to eq(main_subject_ref)
      expect(job['permissions']).to eq('id-token' => 'write', 'contents' => 'read')
      expect(job).not_to have_key('environment')
      expect(steps[credentials_index].dig('with', 'role-to-assume')).to eq('${{ vars.AWS_DRIFT_ROLE_ARN }}')
    end

    it 'fails with a fixed error before the credentials step when AWS_DRIFT_ROLE_ARN is empty',
       requirement: 'a-nightly-workflow-plans-each-environment-with-the-drift-role',
       scenario: 'a-missing-drift-role-arn-fails-before-credentials' do
      index = role_check_index
      expect(index).to be < credentials_index

      empty = run_step(index, values: { role_arn: '' })
      expect(empty[:exit]).not_to eq(0)
      expect(empty[:output]).to include('::error::')

      set = run_step(index, values: { role_arn: 'arn:aws:iam::757721680185:role/greeter-http-drift' })
      expect(set[:exit]).to eq(0), set[:output]
    end

    it 'plans stage and prod from the release commit, as CD does, with -lock=false and -detailed-exitcode',
       requirement: 'a-nightly-workflow-plans-each-environment-with-the-drift-role',
       scenario: 'each-environment-is-planned-as-cd-plans-it' do
      strategy = job.fetch('strategy', {})
      expect(strategy.dig('matrix', 'environment')).to eq(%w[stage prod])
      expect(strategy['fail-fast']).to be(false)

      inits = steps.each_index.select { |i| steps[i]['run'].to_s.match?(/terraform\s.*\binit\b/) }
      main_init = inits.find { |i| !steps[i]['run'].include?('release/') }
      release_init = inits.find { |i| steps[i]['run'].include?("-chdir=release/#{service_root}") }
      expect(main_init).not_to be_nil, 'no init of main\'s root'
      expect(release_init).not_to be_nil, 'no init of the release root'
      [main_init, release_init].each do |i|
        expect(steps[i]['run']).to include('-backend-config=backend/', '.hcl', '-lockfile=readonly')
      end
      expect(steps[outputs_index]['run']).to include('output -raw release_tag', 'output -raw root_ref')

      checkout = release_checkout_index
      expect(steps[checkout].dig('with', 'ref').to_s).to include('root_ref')
      expect(steps[checkout].dig('with', 'persist-credentials')).to be(false)
      package = run_index('runs bin/package-lambda', %r{bin/package-lambda})
      expect(steps[package]['run']).to match(%r{\$\{?GITHUB_WORKSPACE\}?/tmp/lambda-release\.zip})

      plan = steps[plan_index]['run']
      expect(plan).to include("-chdir=release/#{service_root}", '-lock=false', '-detailed-exitcode', '.tfvars',
                              'lambda_zip=', 'release_tag=', 'root_ref=')
      expect(plan).to match(%r{\$\{?GITHUB_WORKSPACE\}?/tmp/lambda-release\.zip})
      order = [main_init, outputs_index, checkout, package, release_init, plan_index]
      expect(order).to eq(order.sort), "the drift job steps are out of order: #{order}"
    end

    it 'refuses a malformed release tag, a malformed root_ref or one not on main, without echoing it',
       requirement: 'a-nightly-workflow-plans-each-environment-with-the-drift-role',
       scenario: 'values-from-state-are-checked-before-use' do
      expect(outputs_index).to be < release_checkout_index
      good = { 'FAKE_RELEASE_TAG' => tag, 'FAKE_ROOT_REF' => ref, 'FAKE_TABLE_NAME' => table, 'FAKE_ANCESTOR' => '0' }

      ok = run_step(outputs_index, fakes: good)
      expect(ok[:exit]).to eq(0), ok[:output]
      expect(ok[:github_output]).to include("release_tag=#{tag}", "root_ref=#{ref}")

      bad = {
        'a tag without the v' => { 'FAKE_RELEASE_TAG' => '0.5.34' },
        'a short root_ref' => { 'FAKE_ROOT_REF' => '0123456' },
        'an upper-case root_ref' => { 'FAKE_ROOT_REF' => ref.upcase },
        'a root_ref not on main' => { 'FAKE_ANCESTOR' => '1' }
      }
      bad.each do |label, fakes|
        result = run_step(outputs_index, fakes: good.merge(fakes))
        value = fakes.values.first

        expect(result[:exit]).not_to eq(0), "#{label} was accepted"
        expect(result[:output]).to include('::error::'), "#{label}: no fixed ::error:: message"
        expect(result[:output]).not_to include(value), "#{label}: the message echoes the value" unless value == '1'
        expect(result[:github_output]).not_to include('root_ref='), "#{label}: root_ref was written"
      end
    end

    it 'passes values only through env and pins every action by commit with a version comment',
       requirement: 'a-nightly-workflow-plans-each-environment-with-the-drift-role',
       scenario: 'values-reach-the-shell-only-through-env' do
      steps.filter_map { |step| step['run'] }.each do |body|
        expect(body).not_to include('${{'), "a run body interpolates an expression: #{body.lines.first}"
      end
      uses = File.read(path).lines.grep(/^\s*-?\s*uses:/)
      expect(uses).not_to be_empty
      expect(uses).to all(match(/@\h{40}\s+#\s*v\d/))
    end
  end

  describe 'requirement: drift fails the job and is summarised without values' do
    it 'passes and says there is no drift when the plan has no change',
       requirement: 'drift-fails-the-job-and-is-summarised-without-values',
       scenario: 'no-change-passes' do
      result = run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => '0', 'FAKE_MARKER' => marker })

      expect(result[:exit]).to eq(0), result[:output]
      expect(result[:summary]).to include('stage')
      expect(result[:summary]).to match(/no drift/i)
    end

    it 'fails on a change and lists its address and the Plan: line in a fenced block',
       requirement: 'drift-fails-the-job-and-is-summarised-without-values',
       scenario: 'a-change-fails-and-is-listed' do
      result = run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => '2', 'FAKE_MARKER' => marker })
      block = fenced(result[:summary])

      expect(result[:exit]).not_to eq(0)
      expect(block).not_to be_nil, 'the summary has no fenced block'
      expect(block).to include('module.api.aws_lambda_function.this', 'Plan: 0 to add, 1 to change, 0 to destroy.')
      expect(result[:summary]).to include('stage')
    end

    it 'fails on a plan error, keeps both streams in the file and logs only the Error: lines',
       requirement: 'drift-fails-the-job-and-is-summarised-without-values',
       scenario: 'a-plan-error-fails' do
      result = run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => '1', 'FAKE_MARKER' => marker })

      expect(result[:exit]).not_to eq(0)
      expect(result[:plan_file]).to include('Error: fake plan failure', 'Error: fake stderr failure')
      expect(result[:output]).to include('Error: fake plan failure', 'Error: fake stderr failure')
      expect(result[:output]).not_to include('detail-stdout', 'detail-stderr')
      expect(result[:summary]).to match(/plan failed/i)
    end

    it 'puts no plan value in the log or the summary',
       requirement: 'drift-fails-the-job-and-is-summarised-without-values',
       scenario: 'no-plan-value-reaches-the-log-or-the-summary' do
      %w[0 1 2].each do |code|
        result = run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => code, 'FAKE_MARKER' => marker })

        expect(result[:output]).not_to include(marker), "exit #{code}: the log has the marker"
        expect(result[:summary]).not_to include(marker), "exit #{code}: the summary has the marker"
      end
    end
  end

  describe 'requirement: each table must have deletion protection on' do
    it 'passes when describe-table reports True',
       requirement: 'each-table-must-have-deletion-protection-on',
       scenario: 'protection-on-passes' do
      result = run_step(protection_index, fakes: { 'FAKE_PROTECTION' => 'True' })

      expect(result[:exit]).to eq(0), result[:output]
      expect(result[:log]).to include('aws dynamodb describe-table', table, 'DeletionProtectionEnabled')
    end

    it 'fails with a fixed error naming the environment when describe-table reports False',
       requirement: 'each-table-must-have-deletion-protection-on',
       scenario: 'protection-off-fails' do
      result = run_step(protection_index, fakes: { 'FAKE_PROTECTION' => 'False' })

      expect(result[:exit]).not_to eq(0)
      error = result[:output].lines.find { |line| line.include?('::error::') }
      expect(error).not_to be_nil, 'no ::error:: line'
      expect(error).to include('stage')
    end

    it 'runs after a failed plan, but not after a failed output step or a cancel',
       requirement: 'each-table-must-have-deletion-protection-on',
       scenario: 'the-check-runs-after-drift' do
      expect(protection_index).to be > plan_index
      outputs_id = steps[outputs_index]['id']
      expect(outputs_id).not_to be_nil, 'the output step has no id'
      guard = condition(steps[protection_index]['if'])

      expect(guard).to include('!cancelled()', "steps.#{outputs_id}.outcome == 'success'")
      expect(guard).not_to include('always()')
    end
  end
end
