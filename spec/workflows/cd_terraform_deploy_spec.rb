# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

# Red tests for the deploy-with-terraform change (capability: terraform-deploy).
#
# Parses .github/workflows/cd.yml and checks how the deploy, restore and prod
# jobs plan, gate, apply and smoke-test with Terraform (design.md D1, D3, D5).
# The examples without `requirement:` metadata are the security checks S1, S3
# and S4 of design.md; they are not OpenSpec scenarios. The S4 examples run each
# smoke step's script with stub terraform, bundle and bin/smoke, so the URL
# check is exercised, not only read. Nothing reaches AWS or GitHub.
RSpec.describe 'CD with Terraform' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:cd) { YAML.safe_load_file(File.join(repo_root, '.github', 'workflows', 'cd.yml'), aliases: true) }
  let(:jobs) { cd.fetch('jobs') }
  let(:fake_bin) { File.join(repo_root, 'spec', 'fixtures', 'cd_smoke', 'bin') }
  let(:deploy_jobs) { { 'deploy-stage' => 'stage', 'deploy-prod' => 'prod' } }
  let(:terraform_jobs) { { 'deploy-stage' => 'stage', 'restore-stage' => 'stage', 'deploy-prod' => 'prod' } }
  let(:root) { 'release/infra/terraform/greeter-http' }
  let(:zip) { %r{\$\{?GITHUB_WORKSPACE\}?/tmp/lambda-release\.zip} }

  def job(name)
    expect(jobs).to have_key(name), "cd.yml has no #{name} job"
    jobs.fetch(name)
  end

  def steps(name) = job(name).fetch('steps', [])

  def runs(name) = steps(name).filter_map { |step| step['run'] }

  # The index of the first step whose run matches, or nil.
  def run_index(name, pattern)
    steps(name).index { |step| step['run'].to_s.match?(pattern) }
  end

  def expect_index(name, pattern, what)
    index = run_index(name, pattern)
    expect(index).not_to be_nil, "#{name} has no step that #{what}"
    index
  end

  def credentials_index(name)
    steps(name).index { |step| step['uses'].to_s.start_with?('aws-actions/configure-aws-credentials@') }
  end

  def apply_index(name) = expect_index(name, /terraform\s.*\bapply\b/, 'applies the saved plan')
  def gate_index(name) = expect_index(name, %r{bin/tf-plan-check --release}, 'runs bin/tf-plan-check --release')

  def smoke_step(name)
    found = steps(name).find { |step| step['id'] == 'smoke' } ||
            steps(name).find { |step| step['run'].to_s.include?('bin/smoke') }
    expect(found).not_to be_nil, "#{name} has no smoke step"
    found
  end

  def inventory_api_id(environment)
    path = File.join(repo_root, 'infra', 'terraform', 'inventory', "greeter-http-#{environment}.json")
    JSON.parse(File.read(path)).fetch('api').fetch('ApiId')
  end

  def endpoint(api_id) = "https://#{api_id}.execute-api.eu-west-2.amazonaws.com"

  # --- the plan gate steps, run sealed with stubs --------------------------------

  def fence_of(count) = '`' * count

  def gate_headings
    { 'deploy-stage' => '### Plan gate (stage)', 'restore-stage' => '### Plan gate (stage restore)',
      'deploy-prod' => '### Plan gate (prod)' }
  end

  # The summary of a gate step: the heading, a blank line, the fence with
  # `text`, the gate text and the closing fence.
  def expected_gate_block(name, text, count)
    "#{gate_headings.fetch(name)}\n\n#{fence_of(count)}text\n#{text}#{fence_of(count)}\n"
  end

  # A stub bin/tf-plan-check in the temporary work directory, never in the
  # repository: it prints FAKE_GATE_TEXT and exits FAKE_GATE_EXIT.
  def write_gate_stub(dir)
    FileUtils.mkdir_p([File.join(dir, 'bin'), File.join(dir, 'tmp')])
    stub = File.join(dir, 'bin', 'tf-plan-check')
    File.write(stub, "#!/bin/sh\nprintf '%s' \"$FAKE_GATE_TEXT\"\nexit \"$FAKE_GATE_EXIT\"\n")
    File.chmod(0o755, stub)
    File.write(File.join(dir, 'summary.md'), '')
  end

  # The whole environment of a sealed gate run: the stubs, then /usr/bin and
  # /bin only, a temporary HOME and no AWS, GitHub or proxy variable.
  def gate_env(dir, text, code)
    { 'PATH' => "#{File.join(repo_root, 'spec', 'fixtures', 'cd_gate', 'bin')}:/usr/bin:/bin", 'HOME' => dir,
      'FAKE_TOOL_LOG' => File.join(dir, 'tools.log'), 'GITHUB_WORKSPACE' => dir,
      'GITHUB_STEP_SUMMARY' => File.join(dir, 'summary.md'), 'FAKE_GATE_TEXT' => text,
      'FAKE_GATE_EXIT' => code.to_s }
  end

  # Runs the gate step of a job with a stub gate that prints `text` and exits
  # `code`. Returns the step's exit code, its output and the job summary.
  def run_gate(name, text, code)
    step = steps(name)[gate_index(name)]
    Dir.mktmpdir do |dir|
      write_gate_stub(dir)
      out, status = Open3.capture2e(gate_env(dir, text, code), '/bin/bash', '-e', '-o', 'pipefail', '-c',
                                    step['run'].to_s, chdir: dir, unsetenv_others: true)
      { exit: status.exitstatus, output: out, summary: File.read(File.join(dir, 'summary.md')) }
    end
  end

  # Runs a smoke step's script with bash in a copy of the main checkout's
  # inventory, with stub terraform and bundle first on PATH and a stub bin/smoke.
  # `${{ }}` values of the step's env become fixed placeholders.
  # A work directory with the main checkout's inventory, a stub bin/smoke and an
  # empty GITHUB_OUTPUT file.
  def prepare_workdir(dir)
    FileUtils.mkdir_p(File.join(dir, 'infra', 'terraform'))
    FileUtils.cp_r(File.join(repo_root, 'infra', 'terraform', 'inventory'), File.join(dir, 'infra', 'terraform'))
    FileUtils.mkdir_p(File.join(dir, 'bin'))
    smoke = File.join(dir, 'bin', 'smoke')
    File.write(smoke, "#!/bin/sh\necho \"smoke GREETER_BASE_URL=${GREETER_BASE_URL}\" >> \"$FAKE_TOOL_LOG\"\nexit 0\n")
    File.chmod(0o755, smoke)
    File.write(File.join(dir, 'github_output'), '')
  end

  # The whole environment of a sealed smoke run (unsetenv_others: true): the
  # stub tools, then /usr/bin and /bin only (no Homebrew or version manager,
  # so no real aws, gh, sam or terraform), a temporary HOME, the stub
  # variables, and the step's own env with every `${{ }}` value replaced. No
  # AWS_*, GH_*, GITHUB_TOKEN or proxy variable passes through.
  def smoke_env(step, dir, api_endpoint)
    env = (step['env'] || {}).to_h { |key, value| [key.to_s, value.to_s.include?('${{') ? 'placeholder' : value.to_s] }
    env.merge('PATH' => "#{fake_bin}:/usr/bin:/bin", 'HOME' => dir,
              'FAKE_TOOL_LOG' => File.join(dir, 'tools.log'), 'FAKE_API_ENDPOINT' => api_endpoint,
              'GITHUB_OUTPUT' => File.join(dir, 'github_output'), 'GITHUB_WORKSPACE' => dir)
  end

  def run_smoke(name, api_endpoint)
    step = smoke_step(name)
    Dir.mktmpdir do |dir|
      prepare_workdir(dir)
      env = smoke_env(step, dir, api_endpoint)
      leaked = env.keys.grep(/\A(AWS_|GH_|GITHUB_TOKEN\z|(HTTPS?|ALL|NO)_PROXY\z)/i)
      expect(leaked).to eq([]), "the smoke step's own env sets #{leaked}"
      out, status = Open3.capture2e(env, '/bin/bash', '-e', '-o', 'pipefail', '-c', step['run'].to_s,
                                    chdir: dir, unsetenv_others: true)
      log = File.join(dir, 'tools.log')
      { exit: status.exitstatus, output: out, log: File.exist?(log) ? File.read(log) : '',
        github_output: File.read(File.join(dir, 'github_output')) }
    end
  end

  describe 'requirement: CD deploys each environment by applying a saved plan' do
    it 'checks out main and the release, then packages, inits, plans, gates and applies in order',
       requirement: 'cd-deploys-each-environment-by-applying-a-saved-plan',
       scenario: 'a-deploy-job-applies-the-plan-it-gated' do
      deploy_jobs.each do |name, environment|
        checkouts = steps(name).select { |step| step['uses'].to_s.start_with?('actions/checkout@') }
        main = checkouts.find { |step| step.dig('with', 'ref').nil? }
        release = checkouts.find { |step| step.dig('with', 'ref') == '${{ needs.resolve.outputs.sha }}' }
        expect(main).not_to be_nil, "#{name} has no checkout of main"
        expect(release).not_to be_nil, "#{name} has no checkout of the release commit"
        expect(main.dig('with', 'persist-credentials')).to be(false)
        expect(release.dig('with', 'path')).to eq('release')
        expect(release.dig('with', 'persist-credentials')).to be(false)

        package = expect_index(name, %r{bin/package-lambda}, 'runs bin/package-lambda')
        init = expect_index(name, /terraform\s.*\binit\b/, 'runs terraform init')
        plan = expect_index(name, /terraform\s.*\bplan\b/, 'runs terraform plan')
        expect(steps(name)[package]['run']).to match(zip)
        expect(steps(name)[init]['run']).to include("-chdir=#{root}", "-backend-config=backend/#{environment}.hcl",
                                                   '-lockfile=readonly')
        expect(steps(name)[plan]['run']).to include("-var-file=#{environment}.tfvars", 'lambda_zip=', 'release_tag=',
                                                   'root_ref=', '-out=')
        expect(steps(name)[plan]['run']).to match(zip)
        order = [package, init, plan, gate_index(name), apply_index(name)]
        expect(order).to eq(order.sort), "#{name} does not package, init, plan, gate and apply in that order"
        expect(steps(name)[apply_index(name)]['run']).to include('.tfplan')
      end
    end

    it 'uses no SAM, no CloudFormation, no rollback script and no stack-name variable',
       requirement: 'cd-deploys-each-environment-by-applying-a-saved-plan',
       scenario: 'no-cd-job-calls-sam-or-cloudformation' do
      all_steps = jobs.values.flat_map { |definition| definition.fetch('steps', []) }
      all_runs = all_steps.filter_map { |step| step['run'] }.join("\n")

      expect(all_steps.map { |step| step['uses'].to_s }).not_to include(a_string_starting_with('aws-actions/setup-sam'))
      expect(all_runs).not_to match(/(^|[\s;&|(])sam\s/)
      expect(all_runs).not_to include('aws cloudformation')
      expect(all_runs).not_to include('infra/rollback.sh')
      expect(YAML.dump(jobs)).not_to match(/vars\.(STAGE|PROD)_STACK_NAME/)
    end

    it 'assumes a CD role only in deploy-stage, restore-stage and deploy-prod, each in its own environment',
       requirement: 'cd-deploys-each-environment-by-applying-a-saved-plan',
       scenario: 'each-job-that-assumes-a-cd-role-declares-its-environment' do
      assuming = jobs.select do |_name, definition|
        definition.fetch('steps', []).any? do |step|
          step['uses'].to_s.start_with?('aws-actions/configure-aws-credentials@')
        end
      end

      expect(assuming.keys).to match_array(terraform_jobs.keys)
      terraform_jobs.each do |name, environment|
        expect(job(name)['environment']).to eq(environment)
        expect(job(name)['permissions']).to eq('id-token' => 'write', 'contents' => 'read')
        expect(steps(name)[credentials_index(name)].dig('with',
'role-to-assume')).to eq('${{ vars.AWS_DEPLOY_ROLE_ARN }}')
      end
    end

    it 'passes the tag, the commit and the URL through env and interpolates nothing into run bodies',
       requirement: 'cd-deploys-each-environment-by-applying-a-saved-plan',
       scenario: 'release-values-reach-the-shell-only-through-env' do
      terraform_jobs.each_key do |name|
        runs(name).each do |body|
          expect(body).not_to include('${{'), "#{name} interpolates an expression into a run body"
        end
        plan = steps(name)[expect_index(name, /terraform\s.*\bplan\b/, 'runs terraform plan')]
        expect(plan.fetch('env', {}).values.join(' ')).to include('needs.resolve.outputs.sha')
      end
      %w[deploy-stage deploy-prod].each do |name|
        plan = steps(name)[expect_index(name, /terraform\s.*\bplan\b/, 'runs terraform plan')]
        expect(plan.fetch('env', {}).values.join(' ')).to include('needs.resolve.outputs.tag')
      end
    end
  end

  describe 'requirement: the smoke checks, k6 and ZAP use the Terraform API endpoint' do
    it 'reads the API URL from the Terraform output after the apply and checks it against the inventory',
       requirement: 'the-smoke-checks-k6-and-zap-use-the-terraform-api-endpoint',
       scenario: 'each-smoke-step-reads-the-terraform-output' do
      terraform_jobs.each do |name, environment|
        smoke = smoke_step(name)
        index = steps(name).index(smoke)

        expect(smoke['run']).to include("-chdir=#{root}", 'output -raw api_endpoint',
                                        "infra/terraform/inventory/greeter-http-#{environment}.json",
                                        'execute-api.eu-west-2.amazonaws.com', 'GREETER_BASE_URL', 'bin/smoke')
        expect(index).to be > apply_index(name)
      end
    end

    it 'gives k6 and ZAP the stage URL only from deploy-stage, through env',
       requirement: 'the-smoke-checks-k6-and-zap-use-the-terraform-api-endpoint',
       scenario: 'k6-and-zap-get-the-stage-url-from-deploy-stage' do
      %w[k6 zap].each do |name|
        env_values = steps(name).flat_map { |step| (step['env'] || {}).values.map(&:to_s) }

        expect(env_values).to include('${{ needs.deploy-stage.outputs.api_url }}')
        runs(name).each do |body|
          expect(body).not_to match(/\bterraform\b|(^|\s)aws\s/), "#{name} runs terraform or aws"
          expect(body).not_to include('needs.deploy-stage')
        end
      end
    end

    it 'gives the acceptance gate no URL or host input',
       requirement: 'the-smoke-checks-k6-and-zap-use-the-terraform-api-endpoint',
       scenario: 'the-gate-is-not-given-a-url' do
      expect(job('gate').fetch('with', {}).keys.grep(/url|host|endpoint|base/i)).to eq([])
    end
  end

  describe 'requirement: the plan gate summary fence is longer than any backtick run' do
    let(:plain_text) do
      "plan-check: import 0, add 0, change 1, destroy 0\nmodule.api.aws_lambda_function.this: update filename\n"
    end
    let(:backtick_address) { "module.api.aws_cloudwatch_log_group.this[\"a#{fence_of(3)}b\"]" }

    it 'fences gate text without backticks with exactly three backticks, as before',
       requirement: 'the-plan-gate-summary-fence-is-longer-than-any-backtick-run',
       scenario: 'gate-text-without-backticks-gets-a-three-backtick-fence' do
      terraform_jobs.each_key do |name|
        result = run_gate(name, plain_text, 0)

        expect(result[:exit]).to eq(0), "#{name}: the step exited #{result[:exit]}: #{result[:output]}"
        expect(result[:summary]).to eq(expected_gate_block(name, plain_text, 3)), "#{name}: the summary differs"
        expect(result[:output]).to include(plain_text), "#{name}: the text did not reach the step's output"
      end
    end

    it 'fences an address that holds a run of three backticks with exactly four backticks',
       requirement: 'the-plan-gate-summary-fence-is-longer-than-any-backtick-run',
       scenario: 'a-backtick-run-in-the-gate-text-gets-a-longer-fence' do
      text = "#{backtick_address}\n"
      terraform_jobs.each_key do |name|
        result = run_gate(name, text, 0)
        fences = result[:summary].lines.map(&:chomp).select { |line| line.start_with?('```') }

        expect(result[:exit]).to eq(0), "#{name}: the step exited #{result[:exit]}: #{result[:output]}"
        expect(fences).to eq(['````text', '````']), "#{name}: the fence lines are #{fences.inspect}"
        expect(result[:summary]).to eq(expected_gate_block(name, text, 4)), "#{name}: the summary differs"
      end
    end

    it 'writes the complete block when the gate refuses the plan and exits with the gate code',
       requirement: 'the-plan-gate-summary-fence-is-longer-than-any-backtick-run',
       scenario: 'a-refused-plan-still-writes-the-complete-block' do
      text = "plan-check: import 0, add 1, change 0, destroy 0\n#{backtick_address}: create\n" \
             "apply from main first (runbook)\n"
      terraform_jobs.each_key do |name|
        result = run_gate(name, text, 1)
        fences = result[:summary].lines.map(&:chomp).select { |line| line.start_with?('```') }

        expect(result[:exit]).to eq(1), "#{name}: the step exited #{result[:exit]}: #{result[:output]}"
        expect(fences).to eq(['````text', '````']), "#{name}: the fence lines are #{fences.inspect}"
        expect(result[:summary]).to eq(expected_gate_block(name, text, 4)), "#{name}: the block is not complete"
      end
    end
  end

  describe 'requirement: release mode of the plan gate allows only release-safe changes' do
    it 'appends the gate output to the job summary with pipefail, before the apply',
       requirement: 'release-mode-of-the-plan-gate-allows-only-release-safe-changes',
       scenario: 'cd-writes-the-gate-s-output-to-the-job-summary-before-applying' do
      terraform_jobs.each_key do |name|
        gate = steps(name)[gate_index(name)]

        expect(gate['run']).to include('GITHUB_STEP_SUMMARY', 'pipefail')
        expect(gate).not_to have_key('continue-on-error')
        expect(gate_index(name)).to be < apply_index(name)
      end
    end
  end

  # --- Security checks (design.md S1, S3, S4); not OpenSpec scenarios ----------

  # S1: only a commit on main is deployed.
  it 'refuses in resolve a release commit that is not on main, before writing its outputs' do
    body = runs('resolve').join("\n")
    compare = body.index('compare/main...')
    output = body.index('GITHUB_OUTPUT')

    expect(compare).not_to be_nil, 'resolve does not compare the commit with main'
    expect(body).to include('identical', 'behind')
    expect(compare).to be < output
    refusal = body.lines.find { |line| line.include?('::error::') && line.match?(/main/) }
    expect(refusal).not_to be_nil, 'resolve has no fixed error for a commit that is not on main'
    expect(refusal).not_to match(/\$\{?(TAG|sha)\b/)
  end

  # S3: a for_each key cannot inject Markdown into the summary a reviewer reads.
  # The fence is chosen from the text (fence_for), so the body holds no literal
  # fence and does not pipe the gate output straight into the summary.
  it 'chooses the summary fence of the gate output with fence_for and writes no literal fence' do
    terraform_jobs.each_key do |name|
      gate = steps(name)[gate_index(name)]['run']

      expect(gate).to match(/fence_for\s*\(\)/), "#{name} does not define fence_for"
      expect(gate).not_to match(/\|\s*tee\b[^\n]*GITHUB_STEP_SUMMARY/), "#{name} pipes the gate output into the summary"
      expect(gate).not_to include('```'), "#{name} writes a literal fence"
    end
  end

  it 'keeps Markdown, HTML and a lone fence line of the gate output inside one block with a six-backtick fence' do
    terraform_jobs.each_key do |name|
      text = "## x\n</details>\n<!-- c -->\n[link](http://example.invalid)\n#{fence_of(3)}\n" \
             "module.api.aws_cloudwatch_log_group.this[\"a#{fence_of(5)}b\"]\n"
      result = run_gate(name, text, 0)
      fences = result[:summary].lines.map(&:chomp).grep(/\A`{6}/)

      expect(result[:exit]).to eq(0), "#{name}: the step exited #{result[:exit]}: #{result[:output]}"
      expect(fences).to eq(['``````text', '``````']), "#{name}: the fence lines are #{fences.inspect}"
      expect(result[:summary]).to eq(expected_gate_block(name, text, 6)), "#{name}: the summary is not one block"
    end
  end

  # F3 (docs-follow-ups design.md): the closing fence is always on its own line.
  it 'puts the closing fence on its own line when the gate text has no final newline' do
    terraform_jobs.each_key do |name|
      text = 'module.api.aws_lambda_function.this: update filename'
      result = run_gate(name, text, 0)

      expect(result[:exit]).to eq(0), "#{name}: the step exited #{result[:exit]}: #{result[:output]}"
      expect(result[:summary]).to eq(expected_gate_block(name, "#{text}\n", 3)), "#{name}: the block does not close"
    end
  end

  # S4: the URL must be the environment's own execute-api endpoint.
  it 'accepts in each smoke step exactly its own environment\'s endpoint and writes it out' do
    terraform_jobs.each do |name, environment|
      url = endpoint(inventory_api_id(environment))
      result = run_smoke(name, url)

      expect(result[:exit]).to eq(0), "#{name} refused its own endpoint: #{result[:output]}"
      expect(result[:log]).to include("GREETER_BASE_URL=#{url}")
      expect(result[:github_output]).to include("api_url=#{url}") if name == 'deploy-stage'
      unexpected = result[:log].lines.map(&:chomp).reject do |line|
        line.match?(/\Aterraform (-chdir=\S+ )?output -raw api_endpoint\z/) ||
          line.start_with?('smoke GREETER_BASE_URL=', 'bundle exec cucumber ')
      end
      expect(unexpected).to eq([]), "#{name} ran more than the Terraform output, bin/smoke and cucumber"
    end
  end

  it 'refuses in each smoke step the other environment\'s endpoint and any other host, before using it' do
    terraform_jobs.each do |name, environment|
      other = environment == 'stage' ? 'prod' : 'stage'
      [endpoint(inventory_api_id(other)), 'https://evil.example.com',
       "#{endpoint(inventory_api_id(environment))}.evil.example.com"].each do |url|
        result = run_smoke(name, url)

        expect(result[:exit]).not_to eq(0), "#{name} accepted #{url}"
        expect(result[:log]).not_to include('smoke GREETER_BASE_URL'), "#{name} ran bin/smoke with #{url}"
        expect(result[:log]).not_to include('cucumber'), "#{name} ran cucumber with #{url}"
        expect(result[:github_output]).not_to include('api_url='), "#{name} wrote api_url for #{url}"
      end
    end
  end
end
