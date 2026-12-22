# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'
require 'yaml'

# Runs the script of the `resolve` step of .github/workflows/cd.yml under
# /bin/bash (3.2 on macOS) with a stub `gh` and a stub `sleep` first on PATH.
# No network and no real sleep.
#
# The stub `gh` answers:
# - `.../commits/<tag>` with the commit sha given to the runner;
# - `.../compare/main...<sha>` with `identical`;
# - `.../actions/workflows/ci.yml/runs...` from a list of answers, one per
#   query, the last one repeating. An answer is an array of rows (a row is the
#   tab-separated text the real `--jq` projection prints: id, path, event,
#   head_branch, head_sha, status, conclusion, created_at) or :fail, which
#   prints the marker on stderr and exits 1.
# It does not run jq: the checks of the script see exactly the rows given.
# The stub `sleep` only logs its arguments.
module CdResolveRunner # rubocop:disable Metrics/ModuleLength
  TAG = 'v0.5.36'
  SHA = '0123456789abcdef0123456789abcdef01234567'
  REPO = 'greeterhq/greeter-http'
  CI_PATH = '.github/workflows/ci.yml'
  MARKER = 'STUB-API-ERROR-TEXT-7Q2'

  GH_STUB = <<~'BASH'
    #!/bin/bash
    dir="$STUB_DIR"
    printf '%s\n' "$*" >> "$dir/gh.log"
    case "$*" in
      *actions/workflows/ci.yml/runs*)
        n=$(cat "$dir/runs.n" 2>/dev/null || echo 0)
        n=$((n + 1))
        echo "$n" > "$dir/runs.n"
        total=$(cat "$dir/resp.total")
        if [ "$n" -gt "$total" ]; then n=$total; fi
        if [ -f "$dir/resp.$n.fail" ]; then
          echo "$STUB_MARKER" >&2
          exit 1
        fi
        cat "$dir/resp.$n"
        exit 0
        ;;
      *compare/main...*)
        echo identical
        exit 0
        ;;
      *repos/*/commits/*)
        echo "$STUB_SHA"
        exit 0
        ;;
    esac
    echo "stub gh: unexpected call" >&2
    exit 1
  BASH

  SLEEP_STUB = <<~'BASH'
    #!/bin/bash
    printf '%s\n' "$*" >> "$STUB_DIR/sleep.log"
    exit 0
  BASH

  Result = Struct.new(:exit, :stdout, :stderr, :github_output, :gh_calls, :sleeps, keyword_init: true) do
    def output = stdout + stderr

    def run_queries = gh_calls.count { |call| call.include?('ci.yml/runs') }
  end

  module_function

  def cd_workflow
    path = File.expand_path('../../.github/workflows/cd.yml', __dir__)
    YAML.safe_load_file(path, aliases: true)
  end

  def resolve_job = cd_workflow.fetch('jobs').fetch('resolve')

  def resolve_step = resolve_job.fetch('steps').find { |step| step['id'] == 'resolve' }

  def resolve_script
    step = resolve_step
    raise 'cd.yml has no step with id "resolve" in the resolve job' unless step && step['run']

    step['run']
  end

  # One row of the stub's answer: what `--jq ... | @tsv` prints for a run.
  def ci_row(**fields)
    row = { id: 100, path: CI_PATH, event: 'push', branch: TAG, sha: SHA, status: 'completed',
            conclusion: 'success', created: '2026-12-22T10:00:00Z' }.merge(fields)
    row.values.join("\t")
  end

  # answers: an array with one answer per query of the runs; see above.
  def run_resolve(answers, tag: TAG, sha: SHA)
    Dir.mktmpdir('cd-resolve') do |dir|
      bin = write_stubs(dir, answers)
      output = File.join(dir, 'github_output')
      File.write(output, '')
      stdout, stderr, status = Open3.capture3(env_for(dir, bin, output, tag, sha), '/bin/bash', '-e', script_file(dir))
      collect(dir, output, stdout, stderr, status)
    end
  end

  def script_file(dir)
    path = File.join(dir, 'resolve.sh')
    File.write(path, resolve_script)
    path
  end

  def env_for(dir, bin, output, tag, sha)
    { 'PATH' => "#{bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}", 'STUB_DIR' => dir, 'STUB_SHA' => sha,
      'STUB_MARKER' => MARKER, 'TAG' => tag, 'REPO' => REPO, 'GH_TOKEN' => 'stub-token',
      'GITHUB_OUTPUT' => output, 'BASH_ENV' => nil }
  end

  def write_stubs(dir, answers)
    bin = File.join(dir, 'bin')
    FileUtils.mkdir_p(bin)
    { 'gh' => GH_STUB, 'sleep' => SLEEP_STUB }.each do |name, body|
      File.write(File.join(bin, name), body)
      File.chmod(0o755, File.join(bin, name))
    end
    File.write(File.join(dir, 'resp.total'), answers.size.to_s)
    answers.each_with_index do |answer, index|
      number = index + 1
      if answer == :fail
        File.write(File.join(dir, "resp.#{number}.fail"), '')
        File.write(File.join(dir, "resp.#{number}"), '')
      else
        File.write(File.join(dir, "resp.#{number}"), answer.map { |row| "#{row}\n" }.join)
      end
    end
    bin
  end

  def collect(dir, output, stdout, stderr, status)
    Result.new(exit: status.exitstatus, stdout: stdout, stderr: stderr, github_output: File.read(output),
               gh_calls: read_lines(File.join(dir, 'gh.log')), sleeps: read_lines(File.join(dir, 'sleep.log')))
  end

  def read_lines(path) = File.exist?(path) ? File.readlines(path, chomp: true) : []
end
