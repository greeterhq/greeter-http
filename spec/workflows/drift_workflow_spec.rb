# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

# Red tests for the detect-drift change (capability: drift-detection) and for
# plan-policy-follow-ups (the plan file and the policy check).
#
# Parses .github/workflows/drift.yml (design.md D3) and runs five of its steps:
# the role ARN check, the output check, the plan, the policy check and the
# protection check. Each run is sealed as in cd_terraform_deploy_spec.rb:
# unsetenv_others, PATH the #!/bin/sh stubs of spec/fixtures/drift/bin then
# /usr/bin:/bin only, a temporary HOME, and only the step's own env with its
# `${{ }}` values replaced. Steps are found by what they run, not by id. The
# policy step is run with HOME, the workspace and RUNNER_TEMP in separate
# directories, a decoy conftest first on PATH and the stub of
# spec/fixtures/policy_step/bin/conftest at $RUNNER_TEMP/conftest/conftest, as
# spec/support/policy_step_runner.rb does for plan.yml. Nothing reaches AWS or
# GitHub.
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
      plan_file: read.call("tmp/drift-#{environment}.txt"), workspace: dir }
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

  # --- the policy step (plan-policy-follow-ups) ---------------------------------

  def policy_name = 'Check the drift plan against the policies'

  def policy_index = index_of("is named \"#{policy_name}\"") { |step| step['name'] == policy_name }

  def install_index = index_of('runs bin/install-conftest') { |step| step['run'].to_s.strip == 'bin/install-conftest' }

  def policy_condition = "!cancelled() && steps.plan.outputs.planned == 'true'"

  def plan_seed = "seed plan text\n"

  def policy_failure(environment = 'stage')
    "::error::the policy check of the drift plan of #{environment} failed; the job summary says why\n"
  end

  # The JSON conftest prints for `--output json`, with one failure per message.
  def conftest_json(*messages, filename: 'drift-stage.json')
    JSON.generate([{ 'filename' => filename, 'namespace' => 'main', 'successes' => 0,
                     'failures' => messages.map { |msg| { 'msg' => msg } } }])
  end

  # The one fenced `text` block of a summary as [fence, lines], or nil when the
  # summary is anything else.
  def summary_block(summary)
    match = summary.strip.match(/\A(`{3,})text\n(.*)\n\1\z/m)
    match && [match[1], match[2].lines.map(&:chomp)]
  end

  def policy_summary_lines(result)
    block = summary_block(result[:summary])
    expect(block).not_to be_nil, "the summary is not one fenced text block: #{result[:summary].inspect}"
    block.last
  end

  # Runs the policy step sealed. Options: environment, conftest (nil for no
  # conftest file, or { exit:, stdout:, stderr: } for the stub), show ({ out:,
  # err:, exit: } for `terraform show`) and env (more variables for the step).
  def policy_run(**options)
    environment = options.fetch(:environment, 'stage')
    step = steps.fetch(policy_index)
    conftest = options.fetch(:conftest, { exit: 0 })
    Dir.mktmpdir do |root|
      dirs = policy_dirs(root, environment)
      install_conftest_stub(dirs, conftest) if conftest
      env = policy_env(step, dirs, environment, options.fetch(:show, {})).merge(options.fetch(:env, {}))
      out, status = Open3.capture2e(env, '/bin/bash', '-e', '-o', 'pipefail', '-c', step['run'].to_s,
                                    chdir: dirs[:workspace], unsetenv_others: true)
      collect_policy(dirs, environment).merge(exit: status.exitstatus, output: out.dup.force_encoding('UTF-8'))
    end
  end

  def policy_dirs(root, environment)
    dirs = %i[workspace home runner_temp decoy].to_h { |name| [name, File.join(root, name.to_s)] }
    dirs.each_value { |dir| FileUtils.mkdir_p(dir) }
    workspace = dirs[:workspace]
    %w[tmp policy/plan release/policy/plan release/infra/terraform/greeter-http].each do |name|
      FileUtils.mkdir_p(File.join(workspace, name))
    end
    { 'github_output' => '', 'summary.md' => '', "tmp/drift-#{environment}.tfplan" => '',
      "tmp/drift-#{environment}.txt" => plan_seed }.each { |name, text| File.write(File.join(workspace, name), text) }
    decoy = File.join(dirs[:decoy], 'conftest')
    File.write(decoy, "#!/bin/sh\necho decoy >> '#{File.join(root, 'decoy.log')}'\nexit 0\n")
    File.chmod(0o755, decoy)
    dirs.merge(decoy_log: File.join(root, 'decoy.log'))
  end

  def install_conftest_stub(dirs, answer)
    dir = File.join(dirs[:runner_temp], 'conftest')
    FileUtils.mkdir_p(dir)
    FileUtils.cp(File.join(repo_root, 'spec', 'fixtures', 'policy_step', 'bin', 'conftest'), File.join(dir, 'conftest'))
    File.chmod(0o755, File.join(dir, 'conftest'))
    { exit: 0, stdout: '', stderr: '' }.merge(answer).each do |key, value|
      File.write(File.join(dir, "stub.#{key}"), value.to_s)
    end
  end

  def policy_env(step, dirs, environment, show)
    step_env(step, dirs[:workspace], { environment: environment })
      .merge('HOME' => dirs[:home], 'RUNNER_TEMP' => dirs[:runner_temp],
             'PATH' => "#{dirs[:decoy]}:#{fake_bin}:/usr/bin:/bin",
             'FAKE_SHOW_OUT' => show.fetch(:out, '{"resource_changes":[]}'), 'FAKE_SHOW_ERR' => show.fetch(:err, ''),
             'FAKE_SHOW_EXIT' => show.fetch(:exit, 0).to_s)
  end

  # Everything the examples read, taken before the temporary directories go.
  def collect_policy(dirs, environment)
    read = ->(path) { File.exist?(path) ? File.read(path, encoding: 'UTF-8') : nil }
    workspace = ->(name) { read.call(File.join(dirs[:workspace], name)) }
    base = "tmp/drift-#{environment}"
    files = { show_json: '.json', plan_text: '.txt', policy_json: '-policy.json', policy_err: '-policy.err' }
            .transform_values { |suffix| workspace.call("#{base}#{suffix}") }
    others = { summary: workspace.call('summary.md').to_s, github_output: workspace.call('github_output').to_s,
               log: workspace.call('tools.log').to_s, decoy_ran: File.exist?(dirs[:decoy_log]),
               workspace: dirs[:workspace], step_home: dirs[:home] }
    files.merge(others).merge(collect_conftest_stub(dirs, read))
  end

  # What the stub conftest recorded; nil values when it did not run.
  def collect_conftest_stub(dirs, read)
    stub = ->(name) { read.call(File.join(dirs[:runner_temp], 'conftest', "stub.#{name}")) }
    home = stub.call('home')
    { conftest_args: stub.call('args')&.lines&.map(&:chomp),
      conftest_env: stub.call('env')&.lines&.to_h { |line| line.chomp.split('=', 2) },
      conftest_home: home, conftest_home_listing: stub.call('home_listing'),
      conftest_home_removed: home ? !File.exist?(home) : nil }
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

  describe 'requirement: the drift summary fence is longer than any backtick run' do
    let(:plan_line) { 'Plan: 0 to add, 1 to change, 0 to destroy.' }

    # What a plan that exits 2 prints for one resource, as FAKE_PLAN_TEXT.
    def plan_text(address)
      "Terraform will perform the following actions:\n\n  # #{address} will be created\n\n#{plan_line}"
    end

    def fence_of(count) = '`' * count

    def drift_run(address)
      run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => '2', 'FAKE_PLAN_TEXT' => plan_text(address) })
    end

    def expected_summary(address, count)
      "### Drift (stage)\n\n#{fence_of(count)}text\n#{address}\n#{plan_line}\n#{fence_of(count)}\n"
    end

    it 'fences addresses without backticks with exactly three backticks, as before',
       requirement: 'the-drift-summary-fence-is-longer-than-any-backtick-run',
       scenario: 'addresses-without-backticks-get-a-three-backtick-fence' do
      address = 'module.api.aws_lambda_function.this'
      result = drift_run(address)

      expect(result[:exit]).to eq(1), result[:output]
      expect(result[:github_output]).to include('planned=true')
      expect(result[:summary]).to eq(expected_summary(address, 3))
    end

    it 'fences an address that holds a run of three backticks with exactly four backticks',
       requirement: 'the-drift-summary-fence-is-longer-than-any-backtick-run',
       scenario: 'an-address-with-a-backtick-run-gets-a-longer-fence' do
      address = 'module.api.aws_cloudwatch_log_group.this["a```b"]'
      result = drift_run(address)
      fences = result[:summary].lines.map(&:chomp).select { |line| line.start_with?('```') }

      expect(result[:exit]).to eq(1), result[:output]
      expect(result[:github_output]).to include('planned=true')
      expect(fences).to eq(['````text', '````']), "the fence lines are #{fences.inspect}"
      expect(result[:summary]).to eq(expected_summary(address, 4))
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

  describe 'requirement: the plan step writes the plan file and reports that it planned' do
    it 'writes the plan with -out to tmp/drift-<env>.tfplan, and nowhere else',
       requirement: 'the-plan-step-writes-the-plan-file-and-reports-that-it-planned',
       scenario: 'the-plan-is-written-to-a-file-in-tmp' do
      %w[0 2 1].each do |code|
        result = run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => code, 'FAKE_MARKER' => marker })
        call = result[:log].lines.find { |line| line.match?(/\bplan\b/) }
        expect(call).not_to be_nil, "exit #{code}: terraform plan was not called"
        arguments = call.split

        expect(arguments).to include("-out=#{result[:workspace]}/tmp/drift-stage.tfplan"), "exit #{code}: #{call}"
        expect(arguments).to include("-chdir=release/#{service_root}", '-lock=false', '-detailed-exitcode')
        expect(arguments.grep(/-out/).size).to eq(1), "exit #{code}: -out appears more than once"
      end
    end

    it 'writes planned=true for the plan exit codes 0 and 2, and not for 1',
       requirement: 'the-plan-step-writes-the-plan-file-and-reports-that-it-planned',
       scenario: 'a-finished-plan-is-marked-as-planned' do
      expected = { '0' => [0, true], '2' => [1, true], '1' => [1, false] }
      expected.each do |code, (exit_code, planned)|
        result = run_step(plan_index, fakes: { 'FAKE_PLAN_EXIT' => code, 'FAKE_MARKER' => marker })
        lines = result[:github_output].lines.map(&:chomp)

        expect(result[:exit]).to eq(exit_code), "exit #{code}: #{result[:output]}"
        expect(lines.include?('planned=true')).to eq(planned), "exit #{code}: GITHUB_OUTPUT holds #{lines}"
        expect(lines.grep(/\Aplanned=/)).to eq([]) unless planned
      end
    end
  end

  describe 'requirement: the drift plan is checked against the policies' do
    let(:kms_denial) { 'log-group-kms-key: module.api.aws_cloudwatch_log_group.access' }
    let(:retention_denial) { 'log-group-retention: module.api.aws_cloudwatch_log_group.access' }
    let(:deletion_denial) { 'dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this' }
    let(:show_root) { "-chdir=release/#{service_root}" }

    it 'installs conftest with bin/install-conftest of main, after Terraform and before the credentials',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'conftest-is-installed-from-main-before-the-credentials' do
      index = install_index
      step = steps[index]

      expect(step.keys & %w[env working-directory]).to eq([])
      expect(index).to be > uses_index('sets up Terraform', 'hashicorp/setup-terraform')
      expect(index).to be < role_check_index
      expect(index).to be < credentials_index
      before = steps.first(credentials_index).flat_map { |earlier| [earlier['run'], earlier['working-directory']] }
      expect(before.compact.grep(%r{release/})).to eq([])
    end

    it 'runs the policy step after the plan and before the protection check, also after drift',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'the-policy-step-runs-after-drift-and-only-when-a-plan-was-written' do
      index = policy_index

      expect(index).to be > plan_index
      expect(index).to be < protection_index
      expect(steps.count { |step| step['name'] == policy_name }).to eq(1)
      expect(condition(steps[index]['if'])).to eq(policy_condition)
      expect(steps[index]).not_to have_key('continue-on-error')
      expect(steps[plan_index]).not_to have_key('continue-on-error')
    end

    it 'names bash as the shell of the policy step, so that it runs with pipefail as the sealed tests do' do
      expect(steps[policy_index]['shell']).to eq('bash')
    end

    it 'summarises a clean plan as policy: pass and prints nothing',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'a-clean-plan-is-summarised-as-policy-pass' do
      show = { out: '{"resource_changes":[]}', err: "show-warning\n" }
      result = policy_run(conftest: { exit: 0 }, show: show)
      workspace = result[:workspace]

      expect(result[:exit]).to eq(0), result[:output]
      expect(result[:output]).to eq('')
      expect(result[:log]).to include("terraform #{show_root} show -json #{workspace}/tmp/drift-stage.tfplan\n")
      expect(result[:show_json]).to eq(show[:out])
      expect(result[:plan_text]).to eq("#{plan_seed}show-warning\n")
      expect(policy_summary_lines(result)).to eq(['policy: pass'])
    end

    it 'fails on a denial, lists each accepted message once and sorted, and logs one fixed line',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'a-denial-fails-the-job-and-is-listed-without-values' do
      messages = [kms_denial, deletion_denial, kms_denial, '::error::forged',
                  "iam-wildcard-resource: module.a.aws_iam_policy.b\n#{retention_denial}",
                  "log-group-kms-key: #{'a' * 282}"]
      expect(messages.last.length).to eq(301)
      result = policy_run(conftest: { exit: 1, stdout: conftest_json(*messages) })

      expect(result[:exit]).to eq(1), result[:output]
      expect(result[:output]).to eq(policy_failure)
      expect(policy_summary_lines(result)).to eq(["policy: #{deletion_denial}", "policy: #{kms_denial}"])
    end

    it 'summarises an error as policy: error, fails, and skips conftest when terraform show failed',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'an-error-fails-the-job-and-is-summarised-as-policy-error' do
      cases = {
        'terraform show exits 1' => { conftest: { exit: 0 }, show: { exit: 1 } },
        'no conftest file' => { conftest: nil },
        'conftest exits 2 with no JSON' => { conftest: { exit: 2 } },
        'conftest exits 2 with a denial' => { conftest: { exit: 2, stdout: conftest_json(deletion_denial) } },
        'conftest exits 1 with output that is not JSON' => { conftest: { exit: 1, stdout: 'not json' } },
        'conftest exits 1 with no failure' => { conftest: { exit: 1, stdout: '[{"filename":"x","successes":1}]' } },
        'conftest exits 1 with a message that does not match' => { conftest: { exit: 1,
                                                                               stdout: conftest_json('Bad: x') } }
      }
      cases.each do |name, options|
        result = policy_run(**options)

        expect(result[:exit]).to eq(1), "#{name}: #{result[:output]}"
        expect(result[:output]).to eq(policy_failure), name
        expect(policy_summary_lines(result)).to eq(['policy: error']), name
        expect(result[:conftest_args]).to be_nil, "#{name}: conftest was called" if name == 'terraform show exits 1'
      end
    end

    it 'runs conftest by its path, with the policies of main, and with only PATH, HOME and XDG_DATA_HOME',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'conftest-runs-by-its-path-with-the-policies-of-main-and-a-bare-environment' do
      outer = { 'AWS_ACCESS_KEY_ID' => 'fake-key', 'AWS_SECRET_ACCESS_KEY' => 'fake-secret',
                'AWS_SESSION_TOKEN' => 'fake-session', 'GITHUB_TOKEN' => 'fake-token' }
      result = policy_run(conftest: { exit: 0 }, env: outer)
      workspace = result[:workspace]
      logged = result[:conftest_env]

      expect(logged).not_to be_nil, "conftest did not run: #{result[:output]}"
      expect(result[:decoy_ran]).to be(false)
      expect(result[:conftest_args]).to eq(['test', '--policy', "#{workspace}/policy/plan", '--output', 'json',
                                            "#{workspace}/tmp/drift-stage.json"])
      expect(logged.keys - %w[PWD SHLVL _]).to contain_exactly('PATH', 'HOME', 'XDG_DATA_HOME')
      expect(logged.keys & outer.keys).to eq([])
      expect(logged['HOME']).to eq(logged['XDG_DATA_HOME'])
      expect(logged['HOME']).not_to eq(result[:step_home])
      expect(result[:conftest_home_listing]).to eq('')
      expect(result[:conftest_home_removed]).to be(true)
      body = steps[policy_index]['run'].to_s.gsub(/\\\n\s*/, ' ')
      expect(body).to match(%r{env -i [^\n]*"?\$\{?RUNNER_TEMP\}?/conftest/conftest})
    end

    it 'puts no plan value in the log, the summary or an artifact',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'no-plan-value-reaches-the-log-the-summary-or-an-artifact' do
      value = 'PLAN-VALUE-MARKER-3X8'
      show = { out: %({"value":"#{value}"}), err: "#{value}\n" }
      runs = {
        'a pass' => { exit: 0, stdout: value, stderr: "#{value}\n" },
        'a denial' => { exit: 1, stdout: conftest_json(deletion_denial, filename: value), stderr: "#{value}\n" },
        'an error' => { exit: 2, stdout: value, stderr: "#{value}\n" }
      }
      runs.each do |name, conftest|
        result = policy_run(conftest: conftest, show: show)

        [result[:output], result[:summary], result[:github_output]].each do |stream|
          expect(stream).not_to include(value), "#{name}: a stream holds the marker"
        end
        files = result.values_at(:show_json, :plan_text, :policy_json, :policy_err)
        expect(files.map { |text| text.to_s.include?(value) }).to eq([true] * 4), "#{name}: a file lacks the marker"
      end
      uses = steps.filter_map { |step| step['uses'] }
      expect(uses.grep(%r{\Aactions/(?:upload-artifact|cache)@})).to eq([])
    end

    it 'fences a summary with more backticks than the longest run inside it',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'a-backtick-run-in-an-address-does-not-close-the-summary-fence' do
      address = 'module.api.aws_cloudwatch_log_group.this["a```b"]'
      message = "log-group-retention: #{address}"
      result = policy_run(conftest: { exit: 1, stdout: conftest_json(message) })
      fence, lines = summary_block(result[:summary]) || [nil, nil]

      expect(fence).not_to be_nil, "the summary is not one fenced text block: #{result[:summary].inspect}"
      expect(fence.length).to be > 3
      expect(lines).to eq(["policy: #{message}"])
    end

    it 'runs the deletion protection check after a failed policy step',
       requirement: 'the-drift-plan-is-checked-against-the-policies',
       scenario: 'the-deletion-protection-check-runs-after-a-failed-policy-step' do
      expect(protection_index).to be > policy_index
      expect(condition(steps[protection_index]['if'])).to eq("!cancelled() && steps.outputs.outcome == 'success'")
    end
  end
end
