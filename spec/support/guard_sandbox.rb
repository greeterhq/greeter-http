# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'timeout'
require 'tmpdir'

# A throwaway git repository for the specs of bin/guard-test-edits and
# bin/agent-stop-check (change guard-and-hook-output, design.md "Test design").
#
# The sandbox holds copies of the two scripts, committed, so the real flag, the
# real log and the real suite are never touched. Stub `bundle`, `openspec` (and,
# on request, `git`) live in a separate directory that comes first on PATH. A stub
# appends its command line to calls.log and prints canned output and a canned
# status. Scripts are started as `bash bin/<name>`, so a script that does not exist
# yet gives exit status 127 and not an exception in the example.
class GuardSandbox
  # The stub commands: canned output, canned status, a log of calls.
  module Stubs
    STUB = <<~'BASH'
      #!/bin/bash
      d=$(cd "$(dirname "$0")" && pwd)
      name=$(basename "$0")
      key=$name
      if [ "$name" = bundle ]; then key=$2; fi
      printf '%s\n' "$name $*" >> "$d/calls.log"
      if [ -f "$d/$key.hook" ]; then bash "$d/$key.hook"; fi
      if [ -n "${STUB_LINES:-}" ]; then
        i=0
        while [ "$i" -lt "$STUB_LINES" ]; do
          printf '%s filler %s\n' "${STUB_TAG:-}" "$i"
          i=$((i + 1))
        done
      fi
      if [ -f "$d/$key.out" ]; then cat "$d/$key.out"; fi
      if [ -f "$d/$key.err" ]; then cat "$d/$key.err" >&2; fi
      status=0
      if [ -f "$d/$key.status" ]; then status=$(cat "$d/$key.status"); fi
      exit "$status"
    BASH

    DEFAULT_OUTPUT = {
      'rspec' => "1 example, 0 failures\n",
      'cucumber' => "1 scenario (1 passed)\n",
      'openspec' => "Totals: 1 passed, 0 failed (1 items)\n"
    }.freeze

    # Canned output for `bundle exec <key>` or `<key>`; hook is a bash script that
    # the stub runs first.
    def stub(key, out: '', err: '', status: 0, hook: nil)
      File.write(File.join(@stubs, "#{key}.out"), out)
      File.write(File.join(@stubs, "#{key}.err"), err)
      File.write(File.join(@stubs, "#{key}.status"), status.to_s)
      hook_path = File.join(@stubs, "#{key}.hook")
      hook ? File.write(hook_path, hook) : FileUtils.rm_f(hook_path)
    end

    def failing_git
      write_executable(File.join(@stubs, 'git'), "#!/bin/bash\necho 'fatal: stub git failure' >&2\nexit 128\n")
    end

    # The command lines the stubs were called with, in order.
    def calls
      slurp(File.join(@stubs, 'calls.log')).lines.map(&:chomp)
    end

    private

    def install_stubs
      %w[bundle openspec].each { |name| write_executable(File.join(@stubs, name), STUB) }
      DEFAULT_OUTPUT.each { |key, out| stub(key, out: out) }
    end

    def write_executable(file, text)
      File.write(file, text)
      File.chmod(0o755, file)
    end
  end

  include Stubs

  Result = Struct.new(:out, :err, :status, :timed_out, keyword_init: true) do
    def output
      "#{out}#{err}"
    end
  end

  REPO_ROOT = File.expand_path('../..', __dir__)
  FLAG_NAME = 'allow-test-edits'
  SCRIPTS = %w[guard-test-edits agent-stop-check].freeze
  GIT_IDENTITY = %w[-c user.name=guard-spec -c user.email=guard-spec -c commit.gpgsign=false].freeze
  GIT_ENV = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1',
              'GIT_DIR' => nil, 'GIT_WORK_TREE' => nil, 'GIT_INDEX_FILE' => nil }.freeze

  attr_reader :root, :stubs, :flag_path

  def initialize
    @root = File.realpath(Dir.mktmpdir('guard-sandbox'))
    @stubs = File.realpath(Dir.mktmpdir('guard-stubs'))
    @flag_path = File.join(@root, 'tmp', FLAG_NAME)
    install_stubs
    init_repository
  end

  def cleanup
    FileUtils.rm_rf([@root, @stubs])
  end

  def flag_name
    FLAG_NAME
  end

  def path(relative)
    File.join(@root, relative)
  end

  # --- files -----------------------------------------------------------------

  def write(relative, text = "x\n")
    FileUtils.mkdir_p(File.dirname(path(relative)))
    File.write(path(relative), text)
  end

  # Changes a file: appends to one that exists, creates one that does not.
  def change(relative)
    exist?(relative) ? File.write(path(relative), "# changed\n", mode: 'a') : write(relative)
  end

  def delete(relative)
    FileUtils.rm_f(path(relative))
  end

  def exist?(relative)
    File.exist?(path(relative)) || File.symlink?(path(relative))
  end

  # '' when the file does not exist, so an absent file is an expectation failure.
  def read(relative)
    slurp(path(relative))
  end

  def mode_of(relative)
    File.exist?(path(relative)) ? File.stat(path(relative)).mode & 0o777 : nil
  end

  # --- git -------------------------------------------------------------------

  def git(*)
    out, err, status = Open3.capture3(GIT_ENV, 'git', *GIT_IDENTITY, *, chdir: @root)
    Result.new(out: out, err: err, status: status.exitstatus, timed_out: false)
  end

  def commit(message = 'sandbox commit')
    git('add', '-A')
    git('commit', '-q', '-m', message)
  end

  # --- the flag --------------------------------------------------------------

  def set_flag(minutes_old = 0)
    FileUtils.mkdir_p(File.dirname(@flag_path))
    FileUtils.rm_f(@flag_path)
    File.write(@flag_path, '')
    time = Time.now - (minutes_old * 60)
    File.utime(time, time, @flag_path)
  end

  def symlink_flag
    FileUtils.mkdir_p(File.dirname(@flag_path))
    target = File.join(@stubs, 'fresh-target')
    File.write(target, '')
    File.symlink(target, @flag_path)
  end

  # --- running scripts ---------------------------------------------------------

  def run_env
    GIT_ENV.merge('PATH' => "#{@stubs}:#{ENV.fetch('PATH')}")
  end

  # Runs `bash bin/<name>` in the sandbox. Options:
  #   stdin:   a String (default '') or an IO the script reads from
  #   env:     extra environment variables
  #   err_to:  a file path that receives stderr
  #   timeout: seconds (default 60); a run that outlives it is killed with its
  #            process group and the result has status nil and timed_out true
  def run_script(name, *, **options)
    tag = File.join(@stubs, "run-#{SecureRandom.hex(4)}")
    stdin = options.fetch(:stdin, '')
    File.write("#{tag}.in", stdin) if stdin.is_a?(String)
    err_path = options.fetch(:err_to, "#{tag}.err")
    spawn_options = { in: stdin.is_a?(String) ? "#{tag}.in" : stdin, out: "#{tag}.out", err: err_path,
                      chdir: @root, pgroup: true }
    pid = Process.spawn(run_env.merge(options.fetch(:env, {})), 'bash', File.join('bin', name), *,
                        **spawn_options)
    status, timed_out = wait_for(pid, options.fetch(:timeout, 60))
    Result.new(out: slurp("#{tag}.out"), err: slurp(err_path), status: status, timed_out: timed_out)
  end

  # The PreToolUse hook mode of the guard, with a payload shaped like Kiro's.
  def guard(tool, input)
    guard_raw(JSON.generate('hook_event_name' => 'PreToolUse', 'cwd' => @root,
                            'tool_name' => tool, 'tool_input' => input))
  end

  def guard_raw(payload)
    run_script('guard-test-edits', stdin: payload)
  end

  def stop_check(**)
    run_script('agent-stop-check', **)
  end

  # Rows of tmp/guard.log: [time, tool, decision, reason, target].
  def log_rows
    read('tmp/guard.log').lines.map { |line| line.chomp.split("\t") }
  end

  private

  def init_repository
    git('init', '-q', '-b', 'main')
    write('.gitignore', "tmp/\n")
    SCRIPTS.each { |name| copy_script(name) }
    commit('initial')
  end

  def copy_script(name)
    source = File.join(REPO_ROOT, 'bin', name)
    return unless File.exist?(source)

    FileUtils.mkdir_p(path('bin'))
    FileUtils.cp(source, path("bin/#{name}"))
    File.chmod(0o755, path("bin/#{name}"))
  end

  def wait_for(pid, timeout)
    Timeout.timeout(timeout) { [Process.wait2(pid).last.exitstatus, false] }
  rescue Timeout::Error
    kill(pid)
    [nil, true]
  end

  def kill(pid)
    Process.kill('KILL', -pid)
  rescue Errno::ESRCH, Errno::EPERM
    nil
  ensure
    reap(pid)
  end

  def reap(pid)
    Process.wait(pid)
  rescue Errno::ECHILD
    nil
  end

  def slurp(file)
    File.exist?(file) ? File.read(file, encoding: 'UTF-8').scrub : ''
  end
end
