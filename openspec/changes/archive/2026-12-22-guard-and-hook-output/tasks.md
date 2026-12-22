# Tasks

Rules for the whole change:

- The agent does not commit, does not edit `.talismanrc`, does not run `pinact`,
  `sam`, `gh`, `aws` or `terraform`, and does not answer a prompt on the user's
  behalf. If the pre-commit scanner later flags a new file, the user decides what to
  do about it.
- The agent never creates, deletes, names or touches the guard's flag file. The user
  opens the guard with `tests-open` in their own terminal. Group 1 needs it open
  (it writes under `spec/`), group 2 needs it open (it edits `bin/guard-test-edits`
  and `.kiro/hooks/tdd-guards.json`, which are protected). The opening expires after
  240 minutes once 2.1 is done, and before that never does; if a write is blocked, the
  agent stops and asks the user to run `tests-open` again.
- Every command's output is redirected to a file under `/tmp` and read from there.
  The agent does not read the output of the full-suite hook.
- Group 2 changes `bin/guard-test-edits`, `bin/agent-stop-check`,
  `.kiro/hooks/tdd-guards.json` and `.kiro/steering/testing-discipline.md` and
  nothing else. No file under `spec/` or `features/` may change in group 2. If a test
  looks wrong, the agent stops and says so.
- The security findings S1 to S11 are in design.md "Security considerations". The
  tasks that fix S1 to S7 carry the finding number; S8 to S10 are accepted.
- Slugs for the `requirement:` and `scenario:` tags follow the repository rule:
  lowercase the heading, replace each run of other characters with `-`, trim `-`.
  Each scenario of `specs/agent-test-guard/spec.md` has exactly one example, tagged
  with its requirement and scenario slug.

Existing tests that must change: **none.** `spec/bin/guard_test_edits_spec.rb` stays
as it is and must pass unchanged before and after group 2; it is the proof that the
decisions of hook mode that existed before are the same (its flag cases use a fresh
`touch`, so expiry does not affect them). The other existing specs that look at
`bin/` or hooks are not affected: `spec/workflows/cd_zap_spec.rb` globs `bin/*` for
the prod URL, which the new script does not contain; `spec/trace_check_spec.rb` reads
the new delta spec and stays red until group 1 is done.

## 1. Red tests

Test files to write, all new. Each uses the helper of 1.1, runs copies of the scripts
in a temporary git repository, puts stub `bundle` and `openspec` first on `PATH`, sets
an old flag time with `File.utime` and never waits.

- [x] 1.1 `spec/support/guard_sandbox.rb`: the helper of design.md "Test design"
  (repository with `.gitignore` for `tmp/`, committed copies of both scripts, git
  configured not to read the user's settings, stub directory with canned output and
  status, a log of stub calls, a method that sets the age of the flag, a runner that
  starts scripts as `bash <path>`). It has no examples.
- [x] 1.2 `spec/bin/guard_test_edits_expiry_spec.rb`, requirement "The opening of the
  guard expires": 230 minutes keeps it open, 250 blocks a file tool, 250 blocks a
  shell write (both reasons from the log), the expired flag is left in place with its
  old time, a symlink to a fresh file is not an open flag (S4). 5 examples.
- [x] 1.3 `spec/bin/guard_test_edits_changed_spec.rb`, requirement "A changed mode
  lists protected paths with uncommitted changes": untracked file in a new directory,
  deleted file, staged and unstaged, rename, path with a space, unprotected changes,
  clean tree, one pattern for both modes, no wait for stdin (a pipe never written, with
  a 5 second timeout), repository config with `core.fsmonitor` set to a script that
  creates a marker file (S3), git failing (stub `git` exits 128). 11 examples, and one without a tag: the git index is not written.
- [x] 1.4 `spec/bin/guard_test_edits_protection_spec.rb`, requirement "The guard
  protects the stop check, Rego tests and createHook": Rego test at two depths, other
  Rego file, the stop check script by file tool and by shell write, the `tool::`
  prefix for `smart_relocate` and `semantic_rename`, `createHook` closed and expired
  (reasons from the log), open, naming the flag, and the matcher of
  `.kiro/hooks/tdd-guards.json` (full match, as the existing spec does, and every tool
  the old matcher matched still matches). The `createHook` example also checks that
  the log line holds no payload text (S6). It also holds requirement "The guard does
  not trust escaped paths": raw payloads with `spec\/a_spec.rb` and
  `\u0073pec/a_spec.rb`, flag absent and fresh (S2); the raw JSON is built as a string,
  not with `JSON.generate`, which would not write the escapes. 9 examples.
- [x] 1.5 `spec/bin/agent_stop_check_guard_spec.rb`, requirements "A protected change
  made while the guard was closed is reported" (7 examples: closed, expired, report printed before the suite starts, change
  made by a script after the guard allowed `cd spec && echo probe > guard_probe_b.txt`,
  25 paths cut to 10, clean tree, git failing) and "An open guard is reported in one line" (3 examples: open with changes,
  minutes left for a 100-minute-old flag, line kept on failure). Each example also
  checks that the flag's file name is not in the output. 10 examples, and one without a tag: a symlink flag (S4).
- [x] 1.6 `spec/bin/agent_stop_check_suite_spec.rb`, requirements "The suite runs in
  order and stops at the first failure" (3: order, arguments and output files; first
  failure stops; two runs at once with no temporary file left), "A passing run prints
  one totals line" (1), "A failure prints a short result on stderr" (7: a load error with no failing example; rspec with 25
  failing examples, cucumber, openspec, crash with no totals line, violation with a
  passing suite, violation with a failing suite) and "The printed text is short" (1:
  150-character paths, a 300-character totals line, an expired flag), "The output
  files are private and never written through a link" (2: modes 700 and 600, a
  symlinked `tmp/agent-stop-check`; S4, S5) and "Printed paths and output lines are
  plain text" (2: a file name with an escape character, a newline plus a forged
  `Guard open` line, `%s`, `$(touch marker)`, a backtick and a leading `-`; a stub
  rspec line with an escape and a carriage return; S1). 16 examples, and one without a tag: a symlinked `tmp` (S4).
- [x] 1.7 `spec/bin/agent_stop_hook_spec.rb`, requirement "The stop hook runs the
  check": the hook entry (trigger, timeout, command with the `source` line built from
  `.ruby-version`), both scripts executable with the `#!/usr/bin/env bash` first line,
  and the text scan for `jq`, GNU-only options and bash 4 syntax. 3 examples.
- [x] 1.8 Run the new files and show them red for the right reason, with the output in
  a file under `/tmp`: `bundle exec rspec spec/bin/guard_test_edits_expiry_spec.rb
  spec/bin/guard_test_edits_changed_spec.rb spec/bin/guard_test_edits_protection_spec.rb
  spec/bin/agent_stop_check_guard_spec.rb spec/bin/agent_stop_check_suite_spec.rb
  spec/bin/agent_stop_hook_spec.rb > /tmp/red.txt 2>&1`. Expected: every other example fails
  on an expectation (an exit status of 0 where 2 is expected, an empty list, a status
  of 127 from `bash bin/agent-stop-check`, a hook command that differs), none on a
  syntax error or on a missing helper. An example that
  guards behavior that already holds may pass; list each one with the reason, and do not
  distort it to make it fail. Then run
  `bundle exec rspec spec/bin/guard_test_edits_spec.rb > /tmp/existing.txt 2>&1` and
  check that it passes.
- [x] 1.9 The user commits the red tests (`test(guard-and-hook-output): red`) before
  group 2 starts. The agent does not commit.

## 2. Implementation

The user keeps the guard open for this group. No file under `spec/` or `features/`
changes here.

- [x] 2.1 `bin/guard-test-edits`, D1: the flag is open only when it is a regular file,
  not a symlink (S4), and `find "$FLAG" -mmin -240` finds it; the `expired` reasons and message; the script
  never touches the flag. Update the header comment (expiry, `--changed`, new
  protected paths, shell writes caught at the end of the turn). Verify with
  `bundle exec rspec spec/bin/guard_test_edits_expiry_spec.rb spec/bin/guard_test_edits_spec.rb`
  into a file under `/tmp`: both green.
- [x] 2.2 `bin/guard-test-edits`, D2: the `--changed` mode before `cat`, using
  `PROT_DIRS`, with bash 3.2 syntax only. Run git as
  `git --no-optional-locks -c core.fsmonitor=false status ...` (S3), print paths with control characters
  replaced by `?` through `LC_ALL=C tr '\000-\037\177' '?'` and `printf '%s\n'` (S1),
  quote every expansion, use no `eval`, and put `--` before any name passed to a
  command. Verify with
  `bundle exec rspec spec/bin/guard_test_edits_changed_spec.rb` green.
- [x] 2.3 `bin/guard-test-edits`, D4: add `bin/agent-stop-check` and the Rego pattern
  to `PROT_DIRS`, strip `tool::`, add the `createHook` arm with the log target `-`
  (S6), and block a file-tool path that holds a backslash with the reason
  `escaped path`, before the other path checks and whatever the flag (S2). Verify with
  `bundle exec rspec spec/bin/guard_test_edits_protection_spec.rb
  spec/bin/guard_test_edits_spec.rb` green except the example of the matcher, which
  needs 2.7.
- [x] 2.4 `bin/agent-stop-check`, guard check and open-guard line (D3 first part) with
  the flag path and 240 minutes (a symlink flag counts as absent); the open line ends
  with `Mention it to the user.` (S7); make it executable. Verify with
  `bundle exec rspec spec/bin/agent_stop_check_guard_spec.rb` green.
- [x] 2.5 `bin/agent-stop-check`, suite and output files (D3 second part): order,
  stop at the first failure, temporary file and rename, `trap`, totals and item
  patterns; `umask 077` at the top (S5); refuse a symlinked `tmp` or
  `tmp/agent-stop-check` with exit 1 before any command runs (S4). Verify with the
  examples of requirements "The suite runs in order and stops at the first failure"
  and "The output files are private and never written through a link" green.
- [x] 2.6 `bin/agent-stop-check`, result and limits (D3 third part): success line,
  failure blocks, 10 entries per list, line cuts, final cap; the violation block is printed before the suite starts. Every path and output line
  goes through the control-character filter and is printed with `printf '%s\n'`
  (S1). Verify with `bundle exec rspec spec/bin/agent_stop_check_suite_spec.rb` green.
- [x] 2.7 `.kiro/hooks/tdd-guards.json`: add `createHook` to the matcher of
  `protect-tests-during-apply`; update its description; change the command of
  `full-suite-when-agent-stops` to
  `source "$HOME/.rvm/environments/ruby-3.3.14" && bin/agent-stop-check`; give it a
  description; keep its name, its trigger and `"timeout": 300`. Do this after 2.4 to
  2.6, so that the Stop hook never calls a script that does not exist. Verify with
  `bundle exec rspec spec/bin/agent_stop_hook_spec.rb spec/bin/guard_test_edits_protection_spec.rb`
  green.
- [x] 2.8 `.kiro/steering/testing-discipline.md`: add the two sentences of design.md
  D5. Verify with `git diff` into a file under `/tmp`: only that file's added lines.

## 3. Verify and docs

- [x] 3.1 Run all new spec files and `spec/bin/guard_test_edits_spec.rb` together,
  output in a file under `/tmp`: green. On macOS run them a second time with
  `PATH=/bin:$PATH` so that `bash` is the system bash 3.2 (check
  `/bin/bash --version` first and say if it is not 3.2).
- [x] 3.2 `bash -n bin/guard-test-edits` and `bash -n bin/agent-stop-check`, with
  `/bin/bash` and with the `bash` on `PATH`, output in a file: no error.
- [x] 3.3 `bundle exec rspec`, `bundle exec cucumber`, `bundle exec rubocop` and
  `openspec validate --all --strict --no-interactive`, each output in its own file
  under `/tmp`; read only the totals line and the failures. `spec/trace_check_spec.rb`
  now passes, which proves each scenario has one tagged example. No `sam validate`: no
  template changes, and the agent does not run `sam`.
- [x] 3.4 Check the openspec failure marker of design.md D3: copy `openspec/` to a
  directory under `/tmp`, break one spec there, run
  `openspec validate --all --strict --no-interactive` in the copy, and read the output
  from a file. If failing items do not start with `✗`, stop and tell the user before
  changing the marker.
- [x] 3.5 Run `bin/agent-stop-check > /tmp/stop-out.txt 2> /tmp/stop-err.txt` once in
  the real repository (it takes about two minutes) and read both files: at most 40
  lines and 3000 characters together, an open-guard line because the user keeps the
  guard open, and a `Passed:` line. Ask the user to look at the result of the next real
  Stop hook run in Kiro and say whether the agent saw it (design.md Risks). The agent
  does not read the hook output.
- [x] 3.6 `git status --short > /tmp/status.txt` and read it: only the files named in
  proposal.md Impact changed, `spec/bin/guard_test_edits_spec.rb` and `.rspec` did
  not, and nothing is committed.
- [x] 3.7 `openspec validate guard-and-hook-output --strict --no-interactive`: valid.
  Tell the user the change is ready for review; the user closes the guard, commits and
  archives it.
