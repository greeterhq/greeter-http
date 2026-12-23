# frozen_string_literal: true

require 'spec_helper'
require 'yaml'
require 'open3'
require 'tmpdir'
require 'fileutils'

# Red tests for the dynamodb-local-second-registry change (capability:
# dependency-scanning, requirement "CI starts a pinned DynamoDB Local image from
# one of two registries"; design.md D1 to D6 and security review S6).
#
# Scenarios 1 to 3 run the real `run` script of the DynamoDB Local step of the
# Functional Test job with /bin/bash -e, in a temporary directory, with a cleared
# environment and a PATH of a stub directory followed by /usr/bin:/bin. The stubs
# for docker, timeout, curl and sleep only append their arguments to a log, so
# nothing here reaches the network or Docker. Scenario 4 reads README.md and the
# workflow files. CI_WORKFLOW points the spec at another file in place of ci.yml,
# as in ci_functional_job_spec.rb.
#
# Each scenario has one set of expectations (the *_problems methods). The same
# expectations check the real script and the wrong versions of a good script that
# is kept below, and they must reject every wrong version.
RSpec.describe 'CI DynamoDB Local image' do
  Outcome = Data.define(:exit_code, :output, :docker, :timeout, :log)

  STUB_NAMES = %w[docker timeout curl sleep].freeze

  let(:digest) { 'sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86' }
  let(:ecr) { "public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@#{digest}" }
  let(:hub) { "amazon/dynamodb-local:3.3.2@#{digest}" }
  let(:unpinned_ecr) { 'public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:latest' }
  let(:run_args) { '--rm -d --name ddb-local -p 8000:8000' }
  let(:jar_args) { '-jar DynamoDBLocal.jar -inMemory -sharedDb' }
  let(:ecr_command) { "docker run #{run_args} #{ecr} #{jar_args}" }
  let(:repo_root) { File.expand_path('../..', __dir__) }
  let(:default_workflow) { File.join(repo_root, '.github', 'workflows', 'ci.yml') }
  let(:workflow_path) { ENV.fetch('CI_WORKFLOW', default_workflow) }
  let(:jobs) { YAML.safe_load_file(workflow_path, aliases: false).fetch('jobs') }

  # A correct step script, as in design.md D2 and D3. Each wrong version below
  # is a copy of it with one change.
  let(:good_script) do
    <<~BASH
      primary=#{ecr}
      fallback=#{hub}
      if timeout 120 docker pull --quiet "$primary"; then
        image=$primary
      else
        echo "::warning::Download of $primary failed. Trying Docker Hub."
        if timeout 120 docker pull --quiet "$fallback"; then
          image=$fallback
        else
          echo "::warning::Download of $fallback failed."
          echo "::error::DynamoDB Local could not be downloaded from public ECR or Docker Hub."
          exit 1
        fi
      fi
      docker run #{run_args} "$image" #{jar_args}
      for _ in $(seq 1 30); do
        if curl -s -o /dev/null http://localhost:8000; then echo "ready"; break; fi
        sleep 1
      done
    BASH
  end

  # ---- the real script -----------------------------------------------------

  # The job named "Functional Test". Raises when it is missing, so the examples
  # cannot pass by checking nothing.
  def functional_job
    job = jobs.values.find { |candidate| candidate['name'] == 'Functional Test' }
    raise 'ci.yml has no job named "Functional Test"' if job.nil?

    job
  end

  # The run text of the one step of the Functional Test job that starts DynamoDB
  # Local. Raises when there is none or more than one.
  def step_script
    runs = functional_job.fetch('steps', []).filter_map { |step| step['run'] }
    runs = runs.select { |run| run.include?('docker run') }
    raise "the Functional Test job has #{runs.size} steps with docker run, not 1" unless runs.size == 1

    runs.first
  end

  # ---- stubs and the runner ------------------------------------------------

  def stub_text(name)
    log = %(printf '%s\\n' "#{name} $*" >> "$STUB_LOG"\n)
    "#!/bin/bash\n#{log}#{stub_body(name)}"
  end

  def stub_body(name)
    case name
    when 'docker'
      <<~BASH
        if [ "$1" = pull ]; then
          for last; do :; done
          case " $FAIL_PULL " in *" $last "*) exit 1 ;; esac
        fi
        exit 0
      BASH
    when 'timeout'
      <<~BASH
        shift
        for last; do :; done
        case " $TIMEOUT_EXPIRE " in *" $last "*) exit 124 ;; esac
        exec "$@"
      BASH
    else
      "exit 0\n"
    end
  end

  def write_stubs(dir)
    FileUtils.mkdir_p(dir)
    STUB_NAMES.each do |name|
      path = File.join(dir, name)
      File.write(path, stub_text(name))
      File.chmod(0o755, path)
    end
  end

  # Raises unless all four stubs exist in the stub directory and are executable.
  # The CI runner has a real docker in /usr/bin, so the PATH alone is not enough.
  def check_stubs!(dir)
    STUB_NAMES.each do |name|
      path = File.join(dir, name)
      raise "stub #{name} is missing or not executable in #{dir}" unless File.file?(path) && File.executable?(path)
    end
  end

  def calls(log, name)
    prefix = "#{name} "
    log.lines.map(&:chomp).select { |line| line.start_with?(prefix) }.map { |line| line.delete_prefix(prefix) }
  end

  def stub_env(stubs, log, fail_pull, timeout_expire)
    { 'PATH' => "#{stubs}:/usr/bin:/bin", 'STUB_LOG' => log,
      'FAIL_PULL' => fail_pull.join(' '), 'TIMEOUT_EXPIRE' => timeout_expire.join(' ') }
  end

  # Runs a script text with /bin/bash -e. A block receives the stub directory
  # before the check, so an example can break a stub.
  def run_script(script, fail_pull: [], timeout_expire: [])
    Dir.mktmpdir('ddb-ci') do |dir|
      stubs = File.join(dir, 'stubs')
      write_stubs(stubs)
      yield stubs if block_given?
      check_stubs!(stubs)
      log = File.join(dir, 'calls.log')
      File.write(File.join(dir, 'step.sh'), script)
      env = stub_env(stubs, log, fail_pull, timeout_expire)
      output, status = Open3.capture2e(env, '/bin/bash', '-e', 'step.sh', chdir: dir, unsetenv_others: true)
      text = File.exist?(log) ? File.read(log) : ''
      raise 'no stub was called, so the script did not run as expected' if text.empty?

      Outcome.new(exit_code: status.exitstatus, output: output, docker: calls(text, 'docker'),
                  timeout: calls(text, 'timeout'), log: text)
    end
  end

  # ---- the expectations ----------------------------------------------------

  def pull(ref) = "pull --quiet #{ref}"
  def run_call(ref) = "run #{run_args} #{ref} #{jar_args}"
  def timeout_call(ref) = "120 docker pull --quiet #{ref}"

  # A list for a failure message, with the two references shortened.
  def show(list) = list.inspect.gsub(ecr, 'ECR').gsub(hub, 'HUB')

  def lines_with(outcome, prefix) = outcome.output.lines.map(&:chomp).select { |line| line.start_with?(prefix) }

  def line_with_one?(lines, ref) = lines.one? { |line| line.include?(ref) }

  # The list of docker calls comes first, so a red run names it first.
  def call_problems(outcome, docker:, timeout:)
    problems = []
    problems << "docker calls: expected #{show(docker)}, got #{show(outcome.docker)}" unless outcome.docker == docker
    unless outcome.timeout == timeout
      problems << "timeout calls: expected #{show(timeout)}, got #{show(outcome.timeout)}"
    end
    problems
  end

  # Scenario 1: the public ECR download works, and Docker Hub is not contacted.
  def ecr_problems(script)
    outcome = run_script(script)
    problems = call_problems(outcome, docker: [pull(ecr), run_call(ecr)], timeout: [timeout_call(ecr)])
    problems << "exit code #{outcome.exit_code}, not 0" unless outcome.exit_code.zero?
    notes = lines_with(outcome, '::warning::') + lines_with(outcome, '::error::')
    problems << "annotation lines: #{show(notes)}" unless notes.empty?
    problems << 'the log names Docker Hub' if outcome.log.include?('amazon/dynamodb-local')
    problems
  end

  # Scenario 2, one case: the first download fails and the second one works.
  def hub_case_problems(script, options, docker)
    outcome = run_script(script, **options)
    problems = call_problems(outcome, docker: docker, timeout: [timeout_call(ecr), timeout_call(hub)])
    problems << "exit code #{outcome.exit_code}, not 0" unless outcome.exit_code.zero?
    warnings = lines_with(outcome, '::warning::')
    problems << "warning lines: #{show(warnings)}" unless warnings.size == 1 && warnings.first.include?(ecr)
    problems << 'an ::error:: line was printed' unless lines_with(outcome, '::error::').empty?
    problems
  end

  # Scenario 2: the first download fails by exit 1, and by a timeout (exit 124).
  def hub_problems(script)
    cases = {
      'pull exit 1' => [{ fail_pull: [ecr] }, [pull(ecr), pull(hub), run_call(hub)]],
      'timeout exit 124' => [{ timeout_expire: [ecr] }, [pull(hub), run_call(hub)]]
    }
    cases.flat_map do |label, (options, docker)|
      hub_case_problems(script, options, docker).map { |problem| "#{label}: #{problem}" }
    end
  end

  # Scenario 3: both downloads fail, and docker run is never called.
  def both_fail_problems(script)
    outcome = run_script(script, fail_pull: [ecr, hub])
    problems = call_problems(outcome, docker: [pull(ecr), pull(hub)], timeout: [timeout_call(ecr), timeout_call(hub)])
    problems << 'the step exited 0' if outcome.exit_code.zero?
    problems + both_fail_note_problems(outcome)
  end

  # One warning for each reference and exactly one error line.
  def both_fail_note_problems(outcome)
    warnings = lines_with(outcome, '::warning::')
    errors = lines_with(outcome, '::error::')
    named = warnings.size == 2 && line_with_one?(warnings, ecr) && line_with_one?(warnings, hub)
    problems = []
    problems << "warning lines: #{show(warnings)}" unless named
    problems << "error lines: #{show(errors)}" unless errors.size == 1
    problems
  end

  # A failure shows every problem in full, one per line.
  def expect_clean(problems)
    expect(problems).to be_empty, "problems:\n#{problems.join("\n")}"
  end

  # ---- wrong versions ------------------------------------------------------

  def change_good(from, to)
    mutated = good_script.sub(from) { to }
    raise "the wrong version was not applied: #{from}" if mutated == good_script

    mutated
  end

  def other_digest(ref) = ref.sub(/.\z/, '7')
  def no_tag(ref) = ref.sub(':3.3.2@', '@')

  # ---- text rules for scenario 4 ------------------------------------------

  # Line continuations joined, so a command is one line.
  def joined(text) = text.gsub(/\s*\\\n\s*/, ' ')

  def docker_runs(text) = joined(text).scan(/docker run [^\n]*/).map(&:strip)

  # Every occurrence of `dynamodb-local` left in the text once each allowed
  # reference is taken out. Case does not matter.
  def stray_references(text, allowed)
    rest = allowed.reduce(text) { |current, ref| current.gsub(ref, '') }
    rest.lines.each_with_index.filter_map do |line, index|
      "line #{index + 1}: #{line.strip}" if line.match?(/dynamodb-local/i)
    end
  end

  # README.md: two commands equal to the public ECR command, and no other name.
  def readme_problems(text)
    problems = []
    unless docker_runs(text) == [ecr_command, ecr_command]
      problems << "docker run commands: expected the ECR command twice, got #{show(docker_runs(text))}"
    end
    problems + stray_references(text, [ecr]).map { |line| "README.md #{line}" }
  end

  # A workflow file may name the two references and nothing else.
  def workflow_problems(name, text) = stray_references(text, [ecr, hub]).map { |line| "#{name} #{line}" }

  def workflow_files
    Dir[File.join(repo_root, '.github', 'workflows', '*.{yml,yaml}')] - [default_workflow] + [workflow_path]
  end

  # ---- examples ------------------------------------------------------------

  it 'starts from public ECR, and does not contact Docker Hub, when the ECR image downloads',
     requirement: 'ci-starts-a-pinned-dynamodb-local-image-from-one-of-two-registries',
     scenario: 'the-public-ecr-image-is-used-when-it-downloads' do
    # The runner refuses to start without all four stubs, executable.
    expect { run_script(good_script) { |dir| FileUtils.rm(File.join(dir, 'docker')) } }.to raise_error(/stub docker/)
    expect { run_script(good_script) { |dir| File.chmod(0o644, File.join(dir, 'timeout')) } }
      .to raise_error(/stub timeout/)

    # The expectations accept a good script and reject each wrong version.
    expect_clean(ecr_problems(good_script))
    wrong = {
      'a second download after the first one worked' =>
        change_good("docker run #{run_args}",
%(timeout 120 docker pull --quiet "$fallback" || true\ndocker run #{run_args})),
      'a first reference with no tag' => change_good("primary=#{ecr}", "primary=#{no_tag(ecr)}")
    }
    wrong.each do |name, script|
      expect(ecr_problems(script)).not_to be_empty, "the expectations accept #{name}"
    end

    expect_clean(ecr_problems(step_script))
  end

  it 'falls back to Docker Hub when the public ECR download fails or times out',
     requirement: 'ci-starts-a-pinned-dynamodb-local-image-from-one-of-two-registries',
     scenario: 'docker-hub-is-used-when-the-public-ecr-download-fails' do
    expect_clean(hub_problems(good_script))
    wrong = {
      'a different digest on the second reference' => change_good("fallback=#{hub}", "fallback=#{other_digest(hub)}"),
      'a second reference with no tag' => change_good("fallback=#{hub}", "fallback=#{no_tag(hub)}")
    }
    wrong.each do |name, script|
      expect(hub_problems(script)).not_to be_empty, "the expectations accept #{name}"
    end

    expect_clean(hub_problems(step_script))
  end

  it 'fails the step, and never calls docker run, when neither registry gives the image',
     requirement: 'ci-starts-a-pinned-dynamodb-local-image-from-one-of-two-registries',
     scenario: 'the-step-fails-when-neither-registry-gives-the-image' do
    expect_clean(both_fail_problems(good_script))
    wrong = { 'docker run after both downloads fail' => change_good("    exit 1\n", '') }
    wrong.each do |name, script|
      expect(both_fail_problems(script)).not_to be_empty, "the expectations accept #{name}"
    end

    expect_clean(both_fail_problems(step_script))
  end

  it 'uses the public ECR image in the README and names no other image anywhere',
     :aggregate_failures,
     requirement: 'ci-starts-a-pinned-dynamodb-local-image-from-one-of-two-registries',
     scenario: 'the-readme-uses-the-public-ecr-image-and-nothing-names-another-image' do
    # The rules accept a good text and report each way of naming another image.
    expect_clean(readme_problems("#{ecr_command}\n\ntext\n\n#{ecr_command}\n"))
    expect_clean(workflow_problems('ci.yml', "image: #{ecr}\nimage: #{hub}\n"))
    readme_samples = {
      'the Docker Hub image in the README' => "#{ecr_command}\n#{ecr_command.sub(ecr, hub)}\n",
      'a third image' => "#{ecr_command}\n#{ecr_command}\ndocker run foo/dynamodb-local:1\n",
      'an unpinned tag' => "#{ecr_command}\n#{ecr_command.sub(ecr, unpinned_ecr)}\n"
    }
    readme_samples.each do |name, text|
      expect(readme_problems(text)).not_to be_empty, "the README rule accepts #{name}"
    end
    workflow_samples = {
      'a third image' => 'docker run foo/dynamodb-local:1',
      'an unpinned tag' => "docker run #{unpinned_ecr}",
      'the second reference with another digest' => "docker pull #{other_digest(hub)}"
    }
    workflow_samples.each do |name, text|
      expect(workflow_problems('ci.yml', text)).not_to be_empty, "the workflow rule accepts #{name}"
    end

    expect_clean(readme_problems(File.read(File.join(repo_root, 'README.md'))))
    workflow_files.each do |path|
      name = path.delete_prefix("#{repo_root}/")
      expect_clean(workflow_problems(name, File.read(path)))
    end
  end
end
