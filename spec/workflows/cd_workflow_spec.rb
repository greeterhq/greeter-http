# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for adopt-acceptance-gate (capability: acceptance-gated-release).
#
# These specs parse .github/workflows/cd.yml and ci.yml and assert the shape the
# OpenSpec scenarios require: job order and `needs`, `if` conditions,
# permissions, the gate call, the restore job and the announce jobs. They check
# structure only; behaviour that needs GitHub (the gate really running, the
# ledger really updating) is verified on the first real release (tasks 4.6).
#
# Each example carries `requirement:` and `scenario:` metadata holding the slugs
# of the OpenSpec headings. Examples without them are checks recorded in
# design.md (security findings S12 to S16) that are not scenarios.
RSpec.describe 'CD workflow structure' do
  let(:workflows_dir) { File.expand_path('../../.github/workflows', __dir__) }
  let(:cd) { YAML.safe_load_file(File.join(workflows_dir, 'cd.yml'), aliases: true) }
  let(:ci) { YAML.safe_load_file(File.join(workflows_dir, 'ci.yml'), aliases: true) }
  let(:jobs) { cd.fetch('jobs') }

  GATE_USES = 'greeterhq/greeter-acceptance/.github/workflows/gate.yml@v1.0.1'
  RESTORE_IF = "always() && needs.deploy-stage.result == 'success' && " \
               "(needs.gate.result == 'failure' || needs.k6.result == 'failure' || needs.zap.result == 'failure')"
  NEW_JOBS = %w[resolve gate restore-stage announce-stage announce-prod].freeze

  def job(name)
    jobs.fetch(name) { raise "cd.yml has no job #{name.inspect}" }
  end

  def needs(name)
    Array(job(name)['needs'])
  end

  # Every job a job depends on, directly or not.
  def needs_closure(name, seen = [])
    needs(name).each do |dep|
      next if seen.include?(dep)

      seen << dep
      needs_closure(dep, seen)
    end
    seen
  end

  def steps(name)
    job(name).fetch('steps')
  end

  def runs(name)
    steps(name).filter_map { |s| s['run'] }
  end

  def index_of_step(name, &block)
    idx = steps(name).index(&block)
    raise "no matching step in #{name}" if idx.nil?

    idx
  end

  def condition(raw)
    raw.to_s.gsub(/\$\{\{|\}\}/, '').gsub(/\s+/, ' ').strip
  end

  describe 'release tag resolution' do
    it 'outputs the tag and the commit sha before stage is deployed',
       requirement: 'release-tag-is-validated-and-resolved-before-any-deployment',
       scenario: 'valid-tag-resolves-to-its-commit' do
      resolve = job('resolve')

      expect(resolve['permissions']).to eq({ 'contents' => 'read', 'actions' => 'read' })
      expect(resolve.fetch('outputs').keys).to include('tag', 'sha')
      body = runs('resolve').join("\n")
      expect(body).to include('gh api')
      expect(body).to include('commits/')
      expect(body).to include('--jq .sha')
      expect(body).to include('[0-9a-f]{40}')
      step_env = steps('resolve').filter_map { |s| s['env'] }.reduce({}, :merge)
      expect(step_env.values.join(' ')).to include('github.event.client_payload.tag')
      expect(needs('deploy-stage')).to include('resolve')
      expect(YAML.dump(job('deploy-stage'))).to include('needs.resolve.outputs.tag')
      expect(YAML.dump(job('deploy-stage'))).not_to include('client_payload')
    end

    it 'fails at resolve for a malformed tag, before anything else can run',
       requirement: 'release-tag-is-validated-and-resolved-before-any-deployment',
       scenario: 'malformed-tag-stops-the-run' do
      body = runs('resolve').join("\n")
      check_at = body.index('[0-9]+\.[0-9]+\.[0-9]+')
      lookup_at = body.index('gh api')

      expect(needs('resolve')).to be_empty
      expect(check_at).not_to be_nil
      expect(body).to include('exit 1')
      expect(check_at).to be < lookup_at
      (jobs.keys - ['resolve']).each do |name|
        expect(needs_closure(name)).to include('resolve'), "#{name} does not depend on resolve"
      end
    end

    it 'never echoes the tag as workflow-command text',
       requirement: 'release-tag-is-validated-and-resolved-before-any-deployment',
       scenario: 'hostile-tag-text-is-not-echoed' do
      lines = runs('resolve').join("\n").lines

      lines.select { |l| l.include?('::') }.each do |line|
        expect(line).not_to match(/\bTAG\b|\btag\b/), "workflow command mentions the tag: #{line.strip}"
      end
      printed = lines.select { |l| l =~ /\b(echo|printf)\b/ && l =~ /\bTAG\b/ }
      expect(printed.reject { |l| l.include?('GITHUB_OUTPUT') }).to be_empty
    end
  end

  describe 'token permissions' do
    it 'grants nothing by default and has every job declare its own',
       requirement: 'workflow-token-permissions-are-explicit',
       scenario: 'default-none-every-job-declares' do
      expect(cd['permissions']).to eq({})
      jobs.each do |name, definition|
        expect(definition).to have_key('permissions'), "#{name} declares no permissions"
      end
    end
  end

  describe 'the acceptance gate' do
    it 'runs for channel http against stage after a successful stage deployment',
       requirement: 'dev-deployment-is-gated-by-the-acceptance-suite',
       scenario: 'gate-runs-after-a-successful-dev-deployment' do
      gate = job('gate')

      expect(gate['uses']).to eq(GATE_USES)
      expect(needs('gate')).to include('resolve', 'deploy-stage')
      expect(gate).not_to have_key('if')
      expect(gate['with']).to include(
        'acceptance_ref' => 'v1.0.1',
        'channel' => 'http',
        'candidate_version' => '${{ needs.resolve.outputs.tag }}',
        'candidate_sha' => '${{ needs.resolve.outputs.sha }}',
        'environment' => 'stage'
      )
    end

    it 'is given no URL, host or secrets, so the target comes from the suite configuration',
       requirement: 'dev-deployment-is-gated-by-the-acceptance-suite',
       scenario: 'gate-target-is-not-supplied-by-the-pipeline' do
      gate = job('gate')

      expect(gate['with'].keys).to contain_exactly(
        'acceptance_ref', 'channel', 'candidate_version', 'candidate_sha', 'environment'
      )
      expect(gate['with'].keys.grep(/url|host|base|target|endpoint/i)).to be_empty
      expect(YAML.dump(gate['with'])).not_to match(%r{https?://})
      expect(gate).not_to have_key('secrets')
    end

    # S16: the gate runs suite code with this repository's token.
    it 'holds exactly contents: read' do
      expect(job('gate')['permissions']).to eq({ 'contents' => 'read' })
    end
  end

  describe 'promotion to prod' do
    it 'cannot start, or ask for approval, when the gate did not pass',
       requirement: 'a-failed-gate-stops-promotion-to-prod',
       scenario: 'gate-failure-blocks-prod' do
      prod = job('deploy-prod')

      expect(needs('deploy-prod')).to include('resolve', 'gate', 'k6')
      expect(prod['if'].to_s).not_to match(/always\(\)|failure\(\)|cancelled\(\)/)
      %w[announce-stage announce-prod].each do |name|
        expect(needs_closure(name)).to include('gate'), "#{name} can run without the gate passing"
      end
      expect(needs_closure('deploy-prod')).not_to include('restore-stage')
    end

    it 'cannot start, ask for approval or announce when the k6 job failed',
       requirement: 'a-failed-gate-stops-promotion-to-prod',
       scenario: 'slo-load-test-failure-blocks-prod' do
      %w[can-i-deploy-prod deploy-prod announce-stage record-stage].each do |name|
        expect(needs_closure(name)).to include('k6'), "#{name} can run without the k6 job passing"
        expect(job(name)['if'].to_s).not_to match(/always\(\)|failure\(\)|cancelled\(\)/)
      end
      expect(needs_closure('deploy-prod')).not_to include('restore-stage')
    end

    it 'is eligible, behind the prod environment, once the gate passed',
       requirement: 'a-failed-gate-stops-promotion-to-prod',
       scenario: 'gate-success-allows-prod-approval' do
      prod = job('deploy-prod')

      expect(prod['environment']).to eq('prod')
      expect(prod).not_to have_key('if')
      expect(needs('deploy-prod')).to include('gate', 'k6')
      expect(YAML.dump(prod)).to include('needs.resolve.outputs.tag')
      expect(YAML.dump(prod)).not_to include('client_payload')
    end
  end

  describe 'restoring stage' do
    # The restore steps of deploy-with-terraform (design.md D5): the ledger tag
    # is packaged by bin/package-lambda, which verifies its checksum, and applied
    # with Terraform with the root at the failed release's commit.
    # Step key and pattern of each restore step, in the order design.md D5 gives.
    RESTORE_STEPS = {
      ledger: ['run', %r{bin/last-good-release}],
      package: ['run', %r{bin/package-lambda}],
      credentials: ['uses', %r{\Aaws-actions/configure-aws-credentials}],
      plan: ['run', /terraform\s.*\bplan\b/],
      gate: ['run', %r{bin/tf-plan-check --release}],
      apply: ['run', /terraform\s.*\bapply\b/],
      smoke: ['run', %r{bin/smoke}]
    }.freeze

    def restore_indices
      RESTORE_STEPS.transform_values do |(key, pattern)|
        index = steps('restore-stage').index { |s| s[key].to_s.match?(pattern) }
        expect(index).not_to be_nil, "restore-stage has no step matching #{pattern.inspect} (design.md D5)"
        index
      end
    end

    def release_checkout
      steps('restore-stage').find do |s|
        s['uses'].to_s.start_with?('actions/checkout@') && s.dig('with', 'ref') == '${{ needs.resolve.outputs.sha }}'
      end
    end

    def step_env(index) = steps('restore-stage')[index].fetch('env', {}).values.join(' ')

    # The root at the failed release's commit; the code of the ledger's release.
    def expect_restore_inputs(indices)
      checkout = release_checkout
      expect(checkout).not_to be_nil, 'restore-stage does not check out the failed release commit'
      expect(checkout&.dig('with', 'path')).to eq('release')
      expect(step_env(indices[:package])).to include('steps.ledger.outputs.good_tag')
      expect_restore_plan(indices[:plan])
    end

    def expect_restore_plan(index)
      expect(steps('restore-stage')[index]['run']).to include('release_tag=', 'root_ref=')
      expect(step_env(index)).to include('steps.ledger.outputs.good_tag', 'needs.resolve.outputs.sha')
    end

    def expect_terraform_restore
      indices = restore_indices
      expect_restore_inputs(indices)
      expect(indices.values).to eq(indices.values.sort), "restore-stage steps are out of order: #{indices}"
    end

    it 'restores the ledger version with Terraform, the failed commit\'s root and smoke checks',
       requirement: 'a-failed-gate-restores-dev-to-the-last-recorded-release',
       scenario: 'dev-is-restored-after-a-gate-failure' do
      restore = job('restore-stage')

      expect(needs('restore-stage')).to contain_exactly('resolve', 'deploy-stage', 'gate', 'k6', 'zap')
      expect(restore['environment']).to eq('stage')
      expect(restore['permissions']).to eq({ 'id-token' => 'write', 'contents' => 'read' })
      expect(condition(restore['if'])).to include("needs.gate.result == 'failure'")
      expect_terraform_restore # the ledger and the package come before the credentials
    end

    it 'restores the ledger version when the gate passed and the k6 job failed',
       requirement: 'a-failed-gate-restores-dev-to-the-last-recorded-release',
       scenario: 'dev-is-restored-after-an-slo-load-test-failure' do
      expect(needs('restore-stage')).to include('k6')
      expect(condition(job('restore-stage')['if'])).to include("needs.k6.result == 'failure'")
      expect(condition(job('restore-stage')['if'])).to include("needs.deploy-stage.result == 'success'")
      expect_terraform_restore
    end

    it 'ends failed after a successful restore',
       requirement: 'a-failed-gate-restores-dev-to-the-last-recorded-release',
       scenario: 'restored-run-is-still-marked-failed' do
      last = steps('restore-stage').last

      expect(last['run']).to match(/\bexit 1\b/)
      expect(last).not_to have_key('continue-on-error')
      expect(steps('restore-stage').none? { |s| s.key?('continue-on-error') }).to be(true)
      expect(job('restore-stage')).not_to have_key('continue-on-error')
    end

    it 'runs only when stage deployed and the gate failed',
       requirement: 'a-failed-gate-restores-dev-to-the-last-recorded-release',
       scenario: 'restore-does-not-run-for-other-outcomes' do
      expect(condition(job('restore-stage')['if'])).to eq(RESTORE_IF)
    end

    it 'packages and verifies the artifact before any credentials or plan, and cannot ignore a failure',
       requirement: 'a-failed-gate-restores-dev-to-the-last-recorded-release',
       scenario: 'corrupt-artifact-is-not-deployed' do
      indices = restore_indices
      package = steps('restore-stage')[indices[:package]]

      expect(indices[:package]).to be < indices[:credentials]
      expect(indices[:package]).to be < indices[:plan]
      expect(package['run']).not_to match(/\|\|\s*(true|:)/)
      expect(package).not_to have_key('continue-on-error')
    end
  end

  describe 'the k6 job credentials' do
    it 'has no AWS credentials step and no id-token permission',
       requirement: 'a-k6-job-gates-promotion-to-prod',
       scenario: 'the-k6-job-has-no-aws-credentials' do
      expect(steps('k6').none? { |s| s['uses'].to_s.start_with?('aws-actions/configure-aws-credentials') }).to be(true)
      expect(job('k6').fetch('permissions', {})).not_to have_key('id-token')
      expect(job('k6')).not_to have_key('environment')
    end
  end

  describe 'announcements' do
    def dispatch_step(name)
      steps(name).find { |s| s['run'].to_s.include?('repos/greeterhq/greeter-acceptance/dispatches') } ||
        raise("#{name} has no dispatch step")
    end

    def step_env_values(step)
      step.fetch('env').values.map(&:to_s)
    end

    it 'announces stage after the gate passes',
       requirement: 'deployed-releases-are-announced-to-the-acceptance-ledgers',
       scenario: 'stage-is-announced-after-the-gate-passes' do
      step = dispatch_step('announce-stage')

      expect(needs('announce-stage')).to include('resolve', 'gate', 'k6')
      expect(job('announce-stage')).not_to have_key('if')
      expect(step['run']).to include('event_type=channel-released')
      expect(step['run']).to include('client_payload[channel]=http')
      expect(step_env_values(step)).to include('${{ needs.resolve.outputs.tag }}',
                                               '${{ needs.resolve.outputs.sha }}', 'stage')
    end

    it 'announces prod after the prod deployment and its smoke pass',
       requirement: 'deployed-releases-are-announced-to-the-acceptance-ledgers',
       scenario: 'prod-is-announced-after-the-prod-smoke-passes' do
      step = dispatch_step('announce-prod')

      expect(needs('announce-prod')).to include('resolve', 'deploy-prod')
      expect(job('announce-prod')).not_to have_key('if')
      expect(step['run']).to include('client_payload[channel]=http')
      expect(step_env_values(step)).to include('${{ needs.resolve.outputs.tag }}',
                                               '${{ needs.resolve.outputs.sha }}', 'prod')
      expect(runs('deploy-prod').join("\n")).to include('bin/smoke') # the smoke is inside deploy-prod
    end

    it 'sends nothing unless the job it depends on succeeded',
       requirement: 'deployed-releases-are-announced-to-the-acceptance-ledgers',
       scenario: 'nothing-is-announced-for-a-failed-stage-or-prod' do
      %w[announce-stage announce-prod].each do |name|
        expect(job(name)['if'].to_s).not_to match(/always\(\)|failure\(\)|cancelled\(\)/)
        expect(job(name)).not_to have_key('continue-on-error')
      end
      expect(needs('announce-stage')).to include('gate', 'k6')
      expect(needs('announce-prod')).to include('deploy-prod')
      expect(job('gate')).not_to have_key('continue-on-error')
      expect(job('deploy-prod')).not_to have_key('continue-on-error')
    end
  end

  describe 'announce token' do
    def mint_step(name)
      steps(name).find { |s| s['uses'].to_s.start_with?('actions/create-github-app-token@') } ||
        raise("#{name} mints no App token")
    end

    def dispatch_index(name)
      index_of_step(name) { |s| s['run'].to_s.include?('repos/greeterhq/greeter-acceptance/dispatches') }
    end

    it 'declares empty permissions on both announce jobs',
       requirement: 'announcements-hold-only-a-single-repository-app-token',
       scenario: 'no-workflow-token-permissions' do
      %w[announce-stage announce-prod].each do |name|
        expect(job(name)).to have_key('permissions')
        expect(job(name)['permissions']).to eq({})
      end
    end

    it 'mints for owner greeterhq and the acceptance repository only, just before use',
       requirement: 'announcements-hold-only-a-single-repository-app-token',
       scenario: 'token-is-scoped-to-one-repository' do
      %w[announce-stage announce-prod].each do |name|
        mint = mint_step(name)

        expect(mint['uses']).to start_with('actions/create-github-app-token@')
        expect(mint['with']).to include(
          'client-id' => '${{ vars.DISPATCH_APP_CLIENT_ID }}',
          'private-key' => '${{ secrets.DISPATCH_APP_PRIVATE_KEY }}',
          'owner' => 'greeterhq',
          'repositories' => 'greeter-acceptance'
        )
        expect(mint['id']).not_to be_nil
        expect(index_of_step(name) { |s| s.equal?(mint) } + 1).to eq(dispatch_index(name))
      end
    end

    it 'requests only the contents write permission',
       requirement: 'announcements-hold-only-a-single-repository-app-token',
       scenario: 'token-permissions-are-narrowed' do
      %w[announce-stage announce-prod].each do |name|
        scoped = mint_step(name)['with'].select { |key, _| key.start_with?('permission-') }

        expect(scoped).to eq({ 'permission-contents' => 'write' })
      end
    end

    it 'passes event values only through env and the token only as GH_TOKEN',
       requirement: 'announcements-hold-only-a-single-repository-app-token',
       scenario: 'event-values-are-not-interpolated-into-scripts' do
      %w[announce-stage announce-prod].each do |name|
        step = steps(name).find { |s| s['run'].to_s.include?('/dispatches') }
        mint = mint_step(name)

        expect(step['run']).not_to include('${{')
        expect(step['run']).not_to match(/\s-F\s|--field\b/)
        expect(step['run']).to match(/\s-f\s/)
        expect(step['env']['GH_TOKEN']).to eq("${{ steps.#{mint['id']}.outputs.token }}")
      end
    end
  end

  # S12: untrusted event data must reach scripts only through env.
  it 'never interpolates event or needs expressions into run bodies of the new jobs' do
    NEW_JOBS.reject { |name| name == 'gate' }.each do |name|
      runs(name).each do |body|
        expect(body).not_to match(/\$\{\{\s*(github\.event|needs)\./),
                            "#{name} interpolates an expression into a run body"
      end
    end
  end

  describe 'lint' do
    it 'runs the acceptance ref check in the lint job',
       requirement: 'the-acceptance-suite-pin-is-consistent',
       scenario: 'lint-runs-the-check' do
      lint_steps = ci.fetch('jobs').fetch('lint').fetch('steps')
      commands = lint_steps.filter_map { |s| s['run'] }

      expect(commands.map(&:strip)).to include('bin/check-acceptance-ref')
      rubocop_at = lint_steps.index { |s| s['run'].to_s.include?('rubocop') }
      check_at = lint_steps.index { |s| s['run'].to_s.strip == 'bin/check-acceptance-ref' }
      expect(check_at).to be > rubocop_at
    end
  end
end
