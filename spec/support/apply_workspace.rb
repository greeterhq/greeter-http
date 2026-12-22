# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'

# The sealed directories, environment and results of
# spec/support/apply_step_runner.rb: the temporary workspace (the tools
# checkout, with merge/ for the Terraform root of github.sha), the stub
# conftest at $RUNNER_TEMP/conftest/conftest, the variables every step gets,
# and what an example reads after a run.
module ApplyWorkspace
  FAKE_BIN = File.expand_path('../fixtures/apply/bin', __dir__)
  WORKSPACE_BIN = File.expand_path('../fixtures/apply/workspace/bin', __dir__)
  FORBIDDEN_TOOLS = /\A(?:aws|curl|wget|git) /
  SERVICE_DIRS = ['tmp', 'bin', 'policy/plan', '.github/workflows', 'merge/.github/workflows',
                  'merge/infra/terraform/greeter-http', 'infra/terraform/greeter-http'].freeze
  SAME_FILES = %w[.github/workflows/apply.yml infra/terraform/greeter-http/.terraform.lock.hcl].freeze

  VALUES = {
    merge_sha: '0123456789abcdef0123456789abcdef01234567', before: 'fedcba9876543210fedcba9876543210fedcba98',
    head_sha: '89abcdef0123456789abcdef0123456789abcdef', number: '42', tag: 'v0.5.34', attempt: '1',
    repo: 'greeterhq/greeter-http', merged_at: '2026-12-22T10:00:00Z', approved: 'false',
    digest: Digest::SHA256.hexdigest('merge plan'), root_ref: '0123456789abcdef0123456789abcdef01234567',
    role_arn: 'arn:aws:iam::123456789012:role/greeter-http-cd-stage'
  }.freeze

  def v(key) = VALUES.fetch(key)

  def base_env(dirs, ctx)
    values = ctx[:values]
    { 'PATH' => "#{FAKE_BIN}:/usr/bin:/bin", 'HOME' => dirs[:home], 'GITHUB_WORKSPACE' => dirs[:workspace],
      'RUNNER_TEMP' => dirs[:runner_temp], 'GITHUB_REPOSITORY' => values[:repo], 'GITHUB_SHA' => values[:merge_sha],
      'GITHUB_RUN_ATTEMPT' => values[:attempt], 'GITHUB_EVENT_PATH' => File.join(dirs[:root], 'event.json'),
      'GITHUB_STEP_SUMMARY' => dirs[:summary], 'GITHUB_ACTIONS' => 'true', 'GITHUB_REF' => 'refs/heads/main',
      'GITHUB_EVENT_NAME' => 'push' }
  end

  def fake_env(dirs, ctx)
    values = ctx[:values]
    { 'FAKE_TOOL_LOG' => File.join(dirs[:root], 'tools.log'), 'FAKE_GH_CALLS' => File.join(dirs[:root], 'gh_calls'),
      'FAKE_GH_BODY' => File.join(dirs[:root], 'gh_body'), 'FAKE_GH_DIR' => dirs[:gh],
      'FAKE_MARKER' => 'PLAN-VALUE-MARKER-5K2', 'FAKE_GH_MARKER' => 'GH-STDERR-MARKER-8M4',
      'FAKE_DIGEST' => values[:digest], 'FAKE_RELEASE_TAG' => values[:tag], 'FAKE_ROOT_REF' => values[:root_ref] }
  end

  def apply_dirs(root, environment, conftest)
    dirs = { root: root, workspace: File.join(root, 'workspace'), home: File.join(root, 'home'),
             runner_temp: File.join(root, 'runner_temp'), summary: File.join(root, 'summary.md'),
             gh: File.join(root, 'gh') }
    %i[workspace home runner_temp gh].each { |name| FileUtils.mkdir_p(dirs[name]) }
    %w[tools.log gh_calls gh_body summary.md].each { |name| File.write(File.join(root, name), '') }
    File.write(File.join(root, 'event.json'), JSON.generate('before' => v(:before), 'after' => v(:merge_sha)))
    prepare_apply_workspace(dirs[:workspace], environment)
    install_conftest_stub(dirs[:runner_temp], conftest)
    dirs
  end

  def prepare_apply_workspace(workspace, environment)
    SERVICE_DIRS.each { |name| FileUtils.mkdir_p(File.join(workspace, name)) }
    Dir[File.join(WORKSPACE_BIN, '*')].each do |stub|
      target = File.join(workspace, 'bin', File.basename(stub))
      FileUtils.cp(stub, target)
      File.chmod(0o755, target)
    end
    SAME_FILES.product(%w[. merge]).each { |name, base| File.write(File.join(workspace, base, name), "same #{name}\n") }
    File.write(File.join(workspace, 'tmp', "plan-#{environment}.json"), '{"resource_changes":[]}')
    File.write(File.join(workspace, 'tmp', "#{environment}.tfplan"), "fake plan\n")
  end

  def install_conftest_stub(runner_temp, answer)
    dir = File.join(runner_temp, 'conftest')
    FileUtils.mkdir_p(dir)
    FileUtils.cp(File.join(FAKE_BIN, 'conftest'), File.join(dir, 'conftest'))
    File.chmod(0o755, File.join(dir, 'conftest'))
    { exit: 0, stdout: '', stderr: '' }.merge(answer).each do |key, text|
      File.write(File.join(dir, "stub.#{key}"), text.to_s)
    end
  end

  # Everything the examples read, taken before the temporary directories go.
  def collect_apply(dirs, results)
    log = read_text(File.join(dirs[:root], 'tools.log'))
    expect(log.lines.grep(FORBIDDEN_TOOLS)).to eq([]), 'a step called aws, curl, wget or git'
    failed = results.find { |result| result[:ran] && result[:exit] != 0 }
    { steps: results, exit: failed ? failed[:exit] : 0, failed: failed&.fetch(:step), log: log,
      output: results.map { |result| result[:output] }.join,
      github_output: results.map { |result| result[:github_output] }.join }.merge(collect_files(dirs))
  end

  def collect_files(dirs)
    stub_args = File.join(dirs[:runner_temp], 'conftest', 'stub.args')
    { gh_calls: read_text(File.join(dirs[:root], 'gh_calls')), summary: read_text(dirs[:summary]),
      files: tmp_text(dirs[:workspace]), conftest_ran: File.exist?(stub_args) }
  end

  def read_text(path) = File.exist?(path) ? File.read(path, encoding: 'UTF-8') : ''

  def tmp_text(workspace)
    paths = Dir.glob(File.join(workspace, 'tmp', '**', '*')).select { |path| File.file?(path) }
    paths.map { |path| read_text(path) }.join("\n")
  end
end
