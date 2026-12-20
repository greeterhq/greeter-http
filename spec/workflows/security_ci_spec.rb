# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'
require 'yaml'

# Structural checks on .github/workflows/ci.yml, cd.yml and bin/security-scan for
# dependency scanning and action pinning (add-dependency-scanning). Nothing here
# touches the network. CI_WORKFLOW, CD_WORKFLOW and SECURITY_SCAN point the spec at
# other files (to prove the examples can fail).
RSpec.describe 'CI security workflow' do
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:workflows_dir) { File.join(repo_root, '.github', 'workflows') }
  let(:workflow) { YAML.safe_load_file(ci_path, aliases: false) }
  let(:cd_workflow) { YAML.safe_load_file(cd_path, aliases: false) }
  let(:jobs) { workflow.fetch('jobs') }

  def ci_path
    ENV.fetch('CI_WORKFLOW', File.join(workflows_dir, 'ci.yml'))
  end

  def cd_path
    ENV.fetch('CD_WORKFLOW', File.join(workflows_dir, 'cd.yml'))
  end

  def scan_path
    ENV.fetch('SECURITY_SCAN', File.join(repo_root, 'bin', 'security-scan'))
  end

  # Every workflow file, with ci.yml and cd.yml replaced by their overrides.
  def workflow_files
    overrides = { 'ci.yml' => ci_path, 'cd.yml' => cd_path }
    Dir.glob(File.join(workflows_dir, '*.yml')).map { |file| overrides.fetch(File.basename(file), file) }
  end

  def security_entry
    entry = jobs.find { |_key, candidate| candidate['name'] == 'Security Test' }
    expect(entry).not_to be_nil, 'ci.yml has no job named "Security Test"'
    entry || ['', {}]
  end

  def runs(job)
    job.fetch('steps', []).filter_map { |step| step['run']&.gsub(/\s+/, ' ')&.strip }
  end

  def in_order?(indexes)
    indexes.none?(&:nil?) && indexes.each_cons(2).all? { |first, second| first <= second }
  end

  def tracked?(path)
    _out, status = Open3.capture2e('git', 'ls-files', '--error-unmatch', path, chdir: repo_root)
    status.success?
  end

  def step_swallows_failure?(job)
    job.key?('continue-on-error') || job.fetch('steps', []).any? { |step| step.key?('continue-on-error') }
  end

  def sends_deploy_release?(step)
    step['run'].to_s.include?('event_type=deploy-release')
  end

  it 'audits the committed lockfile with no bypass',
     :aggregate_failures,
     requirement: 'ci-fails-on-a-known-advisory',
     scenario: 'security-test-job-audits-the-committed-lockfile-with-no-bypass' do
    job = security_entry.last
    commands = runs(job)
    scan_step = job.fetch('steps', []).find { |step| step['run'].to_s.include?('./bin/security-scan') }
    script = File.read(scan_path).gsub(/\s+/, ' ')
    update = script.index('bundle exec bundle-audit update')
    check = script.index('bundle exec bundle-audit check')

    expect(tracked?('Gemfile.lock')).to be(true)
    expect(tracked?('.bundler-audit.yml')).to be(false)
    expect(scan_step).not_to be_nil
    expect((job['env'] || {}).merge(scan_step&.fetch('env', nil) || {})['STRICT'].to_s).to eq('1')
    expect(in_order?([update, check])).to be(true)
    expect(commands.grep(/\bbundle\s+(update|lock)\b|--redownload/)).to be_empty
    expect(commands.join("\n")).not_to include('--ignore')
    expect(script).not_to include('--ignore')
    expect(commands.join("\n")).not_to include('${{')
    expect(step_swallows_failure?(job)).to be(false)
    expect(job).not_to have_key('if')
    # remove-sam: cfn-lint went with the template.
    expect(YAML.dump(job.fetch('steps', []))).not_to include('cfn-lint'), 'the Security Test job still names cfn-lint'
    expect(script).not_to include('cfn-lint'), 'bin/security-scan still names cfn-lint'
  end

  # remove-sam security finding S1: the security job must not install a moving
  # checkov. It verifies no OpenSpec scenario, so it carries no requirement tag.
  it 'installs checkov at the version the Terraform job pins', :aggregate_failures do
    terraform = jobs.values.find { |job| job['name'] == 'Terraform' }
    expect(terraform).not_to be_nil, 'ci.yml has no job named "Terraform"'
    pinned = terraform.to_h.fetch('steps', []).filter_map { |step| step['run'].to_s[/checkov==(\S+)/, 1] }.first
    expect(pinned).not_to be_nil, 'the Terraform job pins no checkov version'
    install = runs(security_entry.last).find { |command| command.include?('pipx install') }

    expect(install).not_to be_nil, 'the Security Test job has no pipx install step'
    expect(install.to_s).to include("pipx install checkov==#{pinned}", "pip install --user checkov==#{pinned}")
  end

  it 'sends the deploy-release dispatch only from the release job, which needs Security Test',
     :aggregate_failures,
     requirement: 'the-release-dispatch-follows-a-passing-security-test',
     scenario: 'only-the-release-job-sends-the-dispatch-and-it-needs-security-test' do
    senders = workflow_files.flat_map do |file|
      YAML.safe_load_file(file, aliases: false).fetch('jobs').flat_map do |key, job|
        job.fetch('steps', []).select { |step| sends_deploy_release?(step) }.map { key }
      end
    end
    release = jobs.fetch('release', {})
    security_key = security_entry.first

    expect(senders).to eq(['release'])
    expect(sends_deploy_release?(release.fetch('steps', []).last || {})).to be(true)
    expect(release['if'].to_s.gsub(/\$\{\{|\}\}/, '').strip).to eq("startsWith(github.ref, 'refs/tags/v')")
    expect(Array(release['needs'])).to include(security_key)
    expect(cd_workflow.fetch('on')).to eq('repository_dispatch' => { 'types' => ['deploy-release'] })
  end

  it 'pins every action in .github/workflows to a commit SHA with a tag comment',
     :aggregate_failures,
     requirement: 'every-action-is-pinned-to-a-commit-sha-with-no-exceptions',
     scenario: 'workflows-in-this-repo-pin-every-action' do
    files = Dir.glob('.github/workflows/*.yml', base: repo_root).sort
    output, status = Open3.capture2e(RbConfig.ruby, File.join(repo_root, 'bin', 'check-action-pins'), *files,
                                     chdir: repo_root)

    expect(files).not_to be_empty
    expect(output).to be_empty
    expect(status.success?).to be(true)
  end

  it 'installs pinact after setup-go and runs it with the tag-only lint flags in the lint job',
     :aggregate_failures,
     requirement: 'every-action-is-pinned-to-a-commit-sha-with-no-exceptions',
     scenario: 'lint-job-installs-and-runs-pinact' do
    steps = jobs.fetch('lint').fetch('steps')
    setup_go = steps.index { |step| step['uses'].to_s.start_with?('actions/setup-go@') }
    install = steps.index do |step|
      step['run'].to_s.include?('go install github.com/suzuki-shunsuke/pinact/v5/cmd/pinact@v5.0.2')
    end
    path = steps.index do |step|
      step['run'].to_s.include?('$(go env GOPATH)/bin') && step['run'].to_s.include?('$GITHUB_PATH')
    end
    lint = steps.index do |step|
      step['run'].to_s.gsub(/\s+/, ' ').include?("pinact run --fix=false --no-api -e '^greeterhq/greeter-acceptance/'")
    end

    expect(steps[setup_go || 0].dig('with', 'go-version')).to eq('stable')
    expect(in_order?([setup_go, install, path, lint])).to be(true)
  end
end
