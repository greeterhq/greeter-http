# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Red tests for the add-dast-zap change (capability: dast-release-gate, with the
# restore scenario of acceptance-gated-release and the header scenario of
# synthetic-traffic).
#
# Parses .github/workflows/cd.yml and checks the zap job and the jobs that wait
# for it. The scan itself is proven by the first real release.
RSpec.describe 'CD zap job' do
  let(:workflows_dir) { File.expand_path('../../.github/workflows', __dir__) }
  let(:cd_path) { File.join(workflows_dir, 'cd.yml') }
  let(:raw) { File.read(cd_path) }
  let(:cd) { YAML.safe_load_file(cd_path, aliases: true) }
  let(:jobs) { cd.fetch('jobs') }
  let(:action_sha) { '5158fe4d9d8fcc75ea204db81317cce7f9e5453d' }
  let(:gated) { %w[can-i-deploy-prod deploy-prod announce-stage record-stage] }
  let(:stage_url) { '${{ needs.deploy-stage.outputs.api_url }}' }

  def job(name)
    expect(jobs).to have_key(name), "cd.yml has no #{name} job"
    jobs.fetch(name)
  end

  def needs(name)
    Array(job(name)['needs'])
  end

  def steps(name)
    job(name).fetch('steps', [])
  end

  def runs(name)
    steps(name).filter_map { |s| s['run'] }
  end

  def needs_closure(name, seen = [])
    needs(name).each do |dep|
      next if seen.include?(dep)

      seen << dep
      needs_closure(dep, seen)
    end
    seen
  end

  def overrides?(name)
    job(name)['if'].to_s.match?(/always\(\)|failure\(\)|cancelled\(\)/)
  end

  def condition(name)
    job(name)['if'].to_s.gsub(/\s+/, ' ').strip
  end

  def checkouts
    steps('zap').select { |s| s['uses'].to_s.start_with?('actions/checkout@') }
  end

  def scan_step
    found = steps('zap').find { |s| s['uses'].to_s.start_with?('zaproxy/action-api-scan@') }
    expect(found).not_to be_nil, 'the zap job has no step using zaproxy/action-api-scan'
    found
  end

  def target_step
    found = steps('zap').find { |s| s['run'].to_s.include?('bin/zap-target') }
    expect(found).not_to be_nil, 'the zap job has no step that runs bin/zap-target'
    found
  end

  def index_of_step(&)
    index = steps('zap').index(&)
    expect(index).not_to be_nil, 'the zap job lacks an expected step'
    index
  end

  def copy_index
    index_of_step { |s| s['run'].to_s.include?('bin/zap-gate') && s['run'].to_s.include?('RUNNER_TEMP') }
  end

  def scan_index
    index_of_step { |s| s['uses'].to_s.start_with?('zaproxy/action-api-scan@') }
  end

  def gate_index
    index_of_step { |s| s['run'].to_s.include?('report_json.json') }
  end

  describe 'requirement: a ZAP scan of dev gates promotion to prod' do
    it 'needs resolve, deploy-stage, gate and k6',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-scan-runs-after-k6' do
      expect(needs('zap')).to include('resolve', 'deploy-stage', 'gate', 'k6')
    end

    it 'is needed by can-i-deploy-prod, deploy-prod, announce-stage and record-stage, with no override',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'promotion-jobs-wait-for-the-scan' do
      gated.each do |name|
        expect(needs(name)).to include('zap'), "#{name} does not need zap"
        expect(overrides?(name)).to be(false), "#{name} runs even when zap failed"
      end
    end

    it 'fails the job and restores stage when the gate blocks, and never lets prod or the announcement run',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'an-unaccepted-medium-or-higher-finding-blocks-prod-and-restores-dev' do
      gate = steps('zap')[gate_index]

      expect(job('zap')).not_to have_key('continue-on-error')
      expect(gate).not_to have_key('continue-on-error')
      expect(gate).not_to have_key('if')
      gated.each { |name| expect(needs_closure(name)).to include('zap') }
      expect(needs_closure('deploy-prod')).not_to include('restore-stage')
      expect(job('deploy-prod')).not_to have_key('if')
      expect(needs('restore-stage')).to include('zap')
      expect(condition('restore-stage')).to include("needs.zap.result == 'failure'")
    end

    it 'pins the scan action by commit with its tag, and sets the scan inputs',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-scan-step-is-pinned-and-reports-without-failing' do
      with = scan_step['with'] || {}

      expect(scan_step['uses']).to eq("zaproxy/action-api-scan@#{action_sha}")
      expect(raw).to match(%r{zaproxy/action-api-scan@#{action_sha}\s+#\s*v0\.10\.0})
      expect(with['docker_name']).to match(%r{\Aghcr\.io/zaproxy/zaproxy@sha256:\h{64}\z})
      expect(with).to include('format' => 'openapi', 'target' => 'tmp/openapi.stage.yaml',
                              'artifact_name' => 'zap-stage')
      expect(with['fail_action'].to_s).to eq('false')
      expect(with['allow_issue_writing'].to_s).to eq('false')
      expect(with).not_to have_key('rules_file_name')
    end

    it 'checks out main for the tools and the release commit, sparsely, for the API description',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-scan-uses-the-release-s-api-description-and-main-s-tools' do
      main, release = checkouts.partition { |s| !(s['with'] || {}).key?('ref') }.then { |m, r| [m.first, r.first] }

      expect(checkouts.size).to eq(2), "expected two checkout steps, found #{checkouts.size}"
      expect(main).not_to be_nil, 'no checkout without a ref'
      expect(release).not_to be_nil, 'no checkout with a ref'
      expect(release['with']).to include(
        'ref' => '${{ needs.resolve.outputs.sha }}',
        'path' => 'release',
        'sparse-checkout' => 'openapi.yaml',
        'sparse-checkout-cone-mode' => false,
        'persist-credentials' => false
      )
      expect(target_step['run']).to include('release/openapi.yaml')
    end

    it 'copies the gate and the exceptions to RUNNER_TEMP before the scan and runs the copies',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-gate-and-the-exceptions-are-copied-out-of-the-workspace-before-the-scan' do
      copy = steps('zap')[copy_index]['run']
      gate = steps('zap')[gate_index]['run']

      expect(copy).to include('.zap/accepted-risks.yaml')
      expect(copy_index).to be < scan_index
      expect(scan_index).to be < gate_index
      expect(gate).to include('RUNNER_TEMP')
      expect(gate).not_to include('bin/zap-gate')
      expect(gate).not_to include('.zap/accepted-risks.yaml')
    end

    it 'references every action of the zap job as owner/repo@<40 hex> with a version comment',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-steps-of-the-scan-job-are-pinned-by-commit' do
      used = steps('zap').filter_map { |s| s['uses'] }

      expect(used.grep(%r{\Aactions/checkout@})).not_to be_empty
      expect(used.grep(%r{\Aruby/setup-ruby@})).not_to be_empty
      expect(used.grep(%r{\Azaproxy/action-api-scan@})).not_to be_empty
      used.each do |uses|
        expect(uses).to match(%r{\A[\w.-]+/[\w.-]+@\h{40}\z})
        expect(raw).to match(/#{Regexp.escape(uses)}\s+#\s*v\d/), "#{uses} has no version comment"
      end
    end

    it 'holds contents: read only, no environment, no AWS credentials, and checkouts that keep no credentials',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-scan-job-holds-only-what-it-needs' do
      expect(job('zap')['permissions']).to eq({ 'contents' => 'read' })
      expect(job('zap')).not_to have_key('environment')
      expect(steps('zap').map { |s| s['uses'].to_s }.grep(/configure-aws-credentials/)).to be_empty
      expect(checkouts).not_to be_empty
      checkouts.each { |c| expect(c.dig('with', 'persist-credentials')).to be(false) }
    end

    it 'runs the gate on the report and the copied exceptions, with no if and no continue-on-error',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'the-gate-runs-on-the-report-and-cannot-be-skipped' do
      gate = steps('zap')[gate_index]

      expect(gate['run']).to include('zap-gate').and include('report_json.json')
      expect(gate).not_to have_key('if')
      expect(gate).not_to have_key('continue-on-error')
      expect(scan_index).to be < gate_index
    end

    it 'stops a stuck scan after 40 minutes',
       requirement: 'a-zap-scan-of-dev-gates-promotion-to-prod',
       scenario: 'a-stuck-scan-cannot-hold-the-deploy-queue' do
      expect(job('zap')['timeout-minutes']).to eq(40)
    end
  end

  describe 'requirement: ZAP never targets the prod stage' do
    it 'passes needs.deploy-stage.outputs.api_url through env and puts no needs expression in a run body',
       requirement: 'zap-never-targets-the-prod-stage',
       scenario: 'the-scan-target-comes-from-deploy-dev-through-env' do
      expect((target_step['env'] || {}).values).to include(stage_url)
      expect(runs('zap').join("\n")).not_to match(/\$\{\{[^}]*needs\./)
    end

    it 'reads the prod URL from smoke-prod.yml, passes it as an argument and keeps no second copy',
       requirement: 'zap-never-targets-the-prod-stage',
       scenario: 'the-prod-url-is-read-from-smoke-prod-yml' do
      smoke = YAML.safe_load_file(File.join(workflows_dir, 'smoke-prod.yml'), aliases: true)
      prod_url = smoke.fetch('env').fetch('GREETER_BASE_URL')
      others = Dir.glob(File.join(File.expand_path('../..', workflows_dir), '{.github/**/*,bin/*}'), File::FNM_DOTMATCH)
                  .select { |f| File.file?(f) && File.basename(f) != 'smoke-prod.yml' }

      expect(target_step['run']).to include('smoke-prod.yml')
      expect(runs('zap').join("\n")).not_to match(/GITHUB_OUTPUT|GITHUB_ENV/)
      expect(others.select { |f| File.read(f).include?(prod_url) }).to be_empty
    end
  end

  describe 'requirement: every ZAP request is marked as synthetic' do
    it 'sets ZAP_AUTH_HEADER and ZAP_AUTH_HEADER_VALUE on the scan step and no ZAP_AUTH_HEADER_SITE',
       requirement: 'every-zap-request-is-marked-as-synthetic',
       scenario: 'the-scan-step-sets-both-zap-auth-header-variables' do
      env = scan_step['env'] || {}

      expect(env['ZAP_AUTH_HEADER']).to eq('X-Greeter-Synthetic')
      expect(env['ZAP_AUTH_HEADER_VALUE'].to_s).to eq('true')
      expect(env).not_to have_key('ZAP_AUTH_HEADER_SITE')
    end
  end

  describe 'requirement: a failed gate restores dev to the last recorded release' do
    it 'restores stage when the zap job fails, keeping the other conditions',
       requirement: 'a-failed-gate-restores-dev-to-the-last-recorded-release',
       scenario: 'dev-is-restored-after-a-zap-scan-failure' do
      restore = condition('restore-stage')

      expect(needs('restore-stage')).to include('zap')
      expect(restore).to include("needs.zap.result == 'failure'")
      expect(restore).to include("needs.deploy-stage.result == 'success'")
      expect(restore).to include("needs.gate.result == 'failure'").and include("needs.k6.result == 'failure'")
      expect(runs('restore-stage').join("\n")).to include('bin/last-good-release').and include('bin/package-lambda')
      expect(runs('restore-stage').join("\n")).to include('bin/tf-plan-check --release')
    end
  end
end
