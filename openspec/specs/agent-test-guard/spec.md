# agent-test-guard Specification

## Purpose
Keeps the agent from changing tests and hook configuration without the user's
knowledge. The user's opening of the test guard expires, a protected change made
while the guard was closed is always reported at the end of the turn, and the
end-of-turn hook prints a short result instead of the full suite output.

## Requirements

### Requirement: The opening of the guard expires

`bin/guard-test-edits` SHALL count the flag as open only when it is a regular file, not a symlink, and `find` with `-mmin -240` finds it, that is when its modification time is less than 240 minutes old. An expired flag SHALL count as closed: the call is blocked, the log reason ends in `flag expired`, and the message says the user must run `tests-open` again. The script SHALL NOT delete or change the flag.

#### Scenario: A flag younger than 240 minutes keeps the guard open

- **WHEN** the modification time of the flag is set 230 minutes back with `File.utime` and an `fs_write` to `spec/a_spec.rb` is checked
- **THEN** the script exits 0, prints nothing on stderr, and logs the reason `protected path, flag present`

#### Scenario: An expired flag blocks a file tool

- **WHEN** the modification time of the flag is set 250 minutes back and an `fs_write` to `spec/a_spec.rb` is checked
- **THEN** the script exits 2, stderr starts with `Blocked:` and names `tests-open`, and the logged reason is `protected path, flag expired`

#### Scenario: An expired flag blocks a shell write

- **WHEN** the modification time of the flag is set 250 minutes back and an `execute_bash` call with `echo hi > spec/zz.txt` is checked
- **THEN** the script exits 2, stderr names `tests-open`, and the logged reason is `shell write to protected path, flag expired`

#### Scenario: An expired flag is left in place

- **WHEN** a call is blocked because the flag is 250 minutes old
- **THEN** the flag still exists and its modification time is unchanged

#### Scenario: A symlink is not an open flag

- **WHEN** the flag is a symlink to a fresh regular file and an `fs_write` to `spec/a_spec.rb` is checked
- **THEN** the script exits 2 and logs the reason `protected path, no flag`

### Requirement: A changed mode lists protected paths with uncommitted changes

`bin/guard-test-edits --changed` SHALL NOT read stdin. It SHALL print, one per line, every protected path with a staged, unstaged, deleted, renamed or untracked change, read from `git status --porcelain=v1 -z --no-renames -uall`, run with `-c core.fsmonitor=false`, and matched with the protected-path pattern of hook mode. It SHALL exit 0 when git worked, with or without lines, and exit 1 with a message on stderr when git fails.

#### Scenario: An untracked file in a new protected directory is listed

- **WHEN** `spec/new_dir/a_spec.rb` is created in a directory git has never seen and `--changed` runs
- **THEN** stdout is exactly `spec/new_dir/a_spec.rb` and the exit status is 0

#### Scenario: A deleted protected file is listed

- **WHEN** a committed file `spec/a_spec.rb` is deleted and `--changed` runs
- **THEN** stdout is exactly `spec/a_spec.rb` and the exit status is 0

#### Scenario: Staged and unstaged changes are listed

- **WHEN** one committed protected file is changed and staged, another is changed and not staged, and `--changed` runs
- **THEN** stdout lists both paths, one per line, and the exit status is 0

#### Scenario: A rename lists the old and the new path

- **WHEN** `git mv spec/a_spec.rb spec/b_spec.rb` is run and `--changed` runs
- **THEN** stdout lists `spec/a_spec.rb` and `spec/b_spec.rb`

#### Scenario: A path with a space is printed whole

- **WHEN** an untracked file `spec/with space_spec.rb` exists and `--changed` runs
- **THEN** stdout is exactly the line `spec/with space_spec.rb`

#### Scenario: Unprotected changes are not listed

- **WHEN** `lib/x.rb` and `policy/a.rego` have uncommitted changes and `--changed` runs
- **THEN** stdout is empty and the exit status is 0

#### Scenario: A clean tree prints nothing

- **WHEN** nothing has an uncommitted change and `--changed` runs
- **THEN** stdout and stderr are empty and the exit status is 0

#### Scenario: Both modes use one protected-path pattern

- **WHEN** the paths `spec/x`, `features/x`, `.kiro/hooks/x.json`, `bin/guard-test-edits`, `bin/agent-stop-check`, `policy/x_test.rego`, `policy/a/b/x_test.rego`, `infra/terraform/greeter-http/tests/x.hcl`, `policy/x.rego` and `lib/x.rb` are each created, checked as an `fs_write` with the flag absent, and listed by `--changed`
- **THEN** a path is listed by `--changed` exactly when the `fs_write` is blocked

#### Scenario: The changed mode does not wait for stdin

- **WHEN** `--changed` runs with a stdin pipe that is never written to or closed
- **THEN** it exits within 5 seconds

#### Scenario: Repository config cannot run a command through git

- **WHEN** the repository config sets `core.fsmonitor` to a script that creates a marker file, `spec/a_spec.rb` is untracked, and `--changed` runs
- **THEN** the marker file does not exist and stdout is exactly `spec/a_spec.rb`

#### Scenario: A failing git makes the changed mode fail

- **WHEN** `git` is a stub that exits 128 and `--changed` runs
- **THEN** the script exits 1, stdout is empty and stderr holds a message

### Requirement: A protected change made while the guard was closed is reported

`bin/agent-stop-check` SHALL run `bin/guard-test-edits --changed`. When the guard is closed or expired and paths are listed, it SHALL exit 1 and print on stderr, before the suite starts, a line that starts `Guard:`, at most 10 of the paths, how many more there are, and an instruction to report the change to the user and not to undo it. When `--changed` fails it SHALL exit 1 and say so. It SHALL never print the flag's file name.

#### Scenario: A change under spec while the guard is closed is a violation

- **WHEN** the flag is absent, `spec/a_spec.rb` is untracked and the stub suite passes
- **THEN** the exit status is 1, the first stderr line starts with `Guard:`, `spec/a_spec.rb` is listed, the text says not to undo the change, and the flag's file name appears nowhere in the output

#### Scenario: An expired flag does not hide a change

- **WHEN** the flag is 250 minutes old, `spec/a_spec.rb` is untracked and the stub suite passes
- **THEN** the exit status is 1 and the first stderr line starts with `Guard:`

#### Scenario: A change made by a script is reported at the end of the turn

- **WHEN** the guard with the flag absent allows the call `cd spec && echo probe > guard_probe_b.txt`, the file is then created, and `bin/agent-stop-check` runs
- **THEN** the guard exited 0 and the check exits 1 with `spec/guard_probe_b.txt` in its `Guard:` report

#### Scenario: More than 10 changed paths are cut at 10

- **WHEN** 25 untracked files exist under `spec/` and the flag is absent
- **THEN** stderr lists 10 of the paths and says 15 more

#### Scenario: The report is printed before the suite starts

- **WHEN** the flag is absent, `spec/a_spec.rb` is untracked, stderr goes to a file and the stub rspec copies that file when it is called
- **THEN** the copy already holds the `Guard:` line and `spec/a_spec.rb`

#### Scenario: A closed guard with a clean tree prints no Guard line

- **WHEN** the flag is absent, nothing has changed and the stub suite passes
- **THEN** the exit status is 0 and no output line starts with `Guard`

#### Scenario: A failing changed mode is reported as a failure

- **WHEN** `git` is a stub that exits 128 and the stub suite passes
- **THEN** the exit status is 1 and the first stderr line starts with `Guard:` and says the changed paths could not be listed

### Requirement: An open guard is reported in one line

While the flag is open, `bin/agent-stop-check` SHALL print one line that says the guard is open and how many minutes are left, within two minutes of the true value, whether or not protected paths changed, and that the agent must mention it to the user. It SHALL NOT print the changed paths or the flag's file name. On success the line goes to stdout, on failure to stderr.

#### Scenario: An open guard with changes prints one line and no paths

- **WHEN** the flag is fresh, `spec/a_spec.rb` is untracked and the stub suite passes
- **THEN** the exit status is 0, stdout has two lines, the first starts with `Guard open` and tells the agent to mention it to the user, and neither the path nor the flag's file name appears in the output

#### Scenario: The minutes left follow the age of the flag

- **WHEN** the modification time of the flag is set 100 minutes back
- **THEN** the guard line gives a number of minutes from 138 to 140

#### Scenario: The open guard line is kept when the suite fails

- **WHEN** the flag is fresh and the stub rspec fails
- **THEN** the exit status is 1 and stderr holds the line that starts with `Guard open`

### Requirement: The suite runs in order and stops at the first failure

After the guard check, whatever it found, `bin/agent-stop-check` SHALL run `bundle exec rspec`, `bundle exec cucumber` and `openspec validate --all --strict --no-interactive`, in that order, with no added option, and SHALL stop at the first command that fails. It SHALL write each command's full stdout and stderr to its own file in `tmp/agent-stop-check/`, through a temporary file that is renamed when the command ends.

#### Scenario: The three commands run in order and their output is kept

- **WHEN** the three stub commands pass
- **THEN** they were called in order with exactly those arguments, and `tmp/agent-stop-check/rspec.txt`, `cucumber.txt` and `openspec.txt` each hold the full stdout and stderr of their command

#### Scenario: A failing command stops the run

- **WHEN** the stub rspec exits 1
- **THEN** the stub cucumber and the stub openspec are never called

#### Scenario: Two runs at the same time do not mix their output

- **WHEN** two runs start together and their stubs print different long outputs
- **THEN** each output file holds the lines of one run only, and no temporary file is left in `tmp/agent-stop-check/`

### Requirement: The output files are private and never written through a link

`bin/agent-stop-check` SHALL set `umask 077`, so that `tmp/agent-stop-check/` has mode 700 and its files mode 600. When `tmp` or `tmp/agent-stop-check` is a symlink, it SHALL exit 1 with a message on stderr, run none of the three commands and write nothing through the link.

#### Scenario: The output files are private

- **WHEN** the three stub commands pass
- **THEN** `tmp/agent-stop-check` has mode 700 and `rspec.txt`, `cucumber.txt` and `openspec.txt` have mode 600

#### Scenario: A symlinked output directory is refused

- **WHEN** `tmp/agent-stop-check` is a symlink to another directory
- **THEN** the exit status is 1, stderr names `tmp/agent-stop-check` as a symlink, no stub command was called, and the other directory is empty

### Requirement: A passing run prints one totals line

When no violation was found and the three commands pass, `bin/agent-stop-check` SHALL exit 0 and print on stdout only the guard-open line, if the guard is open, and one line with the totals of the three commands. It SHALL print nothing on stderr.

#### Scenario: A passing suite prints one line

- **WHEN** the stubs print `1785 examples, 0 failures`, `40 scenarios (40 passed)` and `Totals: 25 passed, 0 failed (25 items)` and the guard is closed with a clean tree
- **THEN** the exit status is 0, stdout is one line that holds all three totals, and stderr is empty

### Requirement: A failure prints a short result on stderr

When a command fails, `bin/agent-stop-check` SHALL exit 1 and print on stderr the command's name, its totals line, the path of its full output file and at most 10 failing examples or scenarios with how many more there are. With no totals line, or no failing item, it SHALL print the last 10 lines of the output instead of the list. A violation and a failure are both printed.

#### Scenario: An rspec failure lists at most 10 examples

- **WHEN** the stub rspec prints 25 failing lines, the first in the quoted form `rspec './spec/a_spec.rb[1:2]'` and the others starting `rspec ./`, a totals line `30 examples, 25 failures` and exits 1
- **THEN** stderr names `rspec`, holds the totals line, lists the first 10 of the lines, says 15 more and gives `tmp/agent-stop-check/rspec.txt`, and the exit status is 1

#### Scenario: A cucumber failure names the command and its scenarios

- **WHEN** the stub rspec passes and the stub cucumber prints two lines that start `cucumber features/`, `5 scenarios (2 failed, 3 passed)` and exits 1
- **THEN** stderr names `cucumber`, holds the totals line and both lines, and gives `tmp/agent-stop-check/cucumber.txt`

#### Scenario: An openspec failure prints its totals line and failing items

- **WHEN** the stubs for rspec and cucumber pass and the stub openspec prints two lines that start with `✗`, `Totals: 23 passed, 2 failed (25 items)` and exits 1
- **THEN** stderr names `openspec`, holds the totals line and both lines, and gives `tmp/agent-stop-check/openspec.txt`

#### Scenario: A crash without a totals line prints the last 10 lines

- **WHEN** the stub rspec prints 30 numbered lines with no totals line and exits 1
- **THEN** stderr holds lines 21 to 30 and not line 20, and gives `tmp/agent-stop-check/rspec.txt`

#### Scenario: A load error with no failing example prints the last 10 lines

- **WHEN** the stub rspec prints 30 numbered lines, then `0 examples, 0 failures, 1 error occurred outside of examples`, and exits 1
- **THEN** stderr holds the totals line and lines 22 to 30, not line 21, and gives `tmp/agent-stop-check/rspec.txt`

#### Scenario: A violation with a passing suite exits 1 and shows both

- **WHEN** the flag is absent, `spec/a_spec.rb` is untracked and the stub suite passes
- **THEN** the exit status is 1, stdout is empty, and stderr holds the `Guard:` report and the one totals line

#### Scenario: A violation with a failing suite prints both lists

- **WHEN** the flag is absent, 30 files under `spec/` are untracked and the stub rspec prints 30 lines that start `rspec ./` and fails
- **THEN** stderr lists 10 paths and says 20 more, and lists 10 failing examples and says 20 more

### Requirement: The printed text is short

`bin/agent-stop-check` SHALL print at most 40 lines and 3000 characters in total, on stdout and stderr together, whatever the commands print. A failing example, scenario, path or output line is cut to 100 characters, any other printed line to 200.

#### Scenario: The worst case stays within the limits

- **WHEN** the flag is expired, 30 untracked paths of 150 characters exist, and the stub rspec prints 30 failing lines and a totals line of 300 characters
- **THEN** stdout and stderr together hold at most 40 lines and 3000 characters, and no listed path or example line is longer than 100 characters

### Requirement: Printed paths and output lines are plain text

`bin/agent-stop-check` and `bin/guard-test-edits --changed` SHALL print each file path and each line of command output with every control character (bytes 0 to 31 and 127) replaced by `?`. They SHALL treat names and output only as data: never through `eval`, as a `printf` format, or in an unquoted expansion.

#### Scenario: A hostile file name is printed as plain text

- **WHEN** untracked files under `spec/` have names with an escape character, a newline followed by `Guard open: about 200 minutes left.`, `%s`, `$(touch marker)`, a backtick and a leading `-`, and `bin/agent-stop-check` runs with the flag absent
- **THEN** the output has no byte below 32 other than newlines, no forged line that starts with `Guard open`, the names appear literally, and no marker file exists

#### Scenario: A hostile output line is printed as plain text

- **WHEN** the stub rspec prints a failing line that holds an escape character and a carriage return, and fails
- **THEN** stderr holds that line with each control character replaced by `?`

### Requirement: The guard does not trust escaped paths

`bin/guard-test-edits` SHALL block, whatever the flag, a call of `fs_write`, `str_replace`, `fs_append`, `delete_file`, `smart_relocate` or `semantic_rename` whose path argument contains a backslash, because a JSON escape such as `\/` or `\u0073` can hide a protected path from the text match. The logged reason is `escaped path`.

#### Scenario: A path with a JSON escape is blocked

- **WHEN** raw payloads with the path `spec\/a_spec.rb` and with the path `\u0073pec/a_spec.rb` are checked, once with the flag absent and once with a fresh flag
- **THEN** all four calls exit 2 and log the reason `escaped path`

### Requirement: The guard protects the stop check, Rego tests and createHook

`bin/guard-test-edits` SHALL protect `bin/agent-stop-check` and, at any depth, `policy/**/*_test.rego`; other `.rego` files stay writable. It SHALL remove a leading `tool::` from the tool name before deciding. While the guard is closed it SHALL block `createHook` by name alone, and at any time block it when an argument names the flag. The hook matcher SHALL include `createHook`.

#### Scenario: A Rego test at any depth is protected

- **WHEN** an `fs_write` to `policy/a_test.rego` and one to `policy/x/y/b_test.rego` are checked with the flag absent
- **THEN** both exit 2 with a message that starts `Blocked:`

#### Scenario: Other Rego files stay writable

- **WHEN** an `fs_write` to `policy/a.rego` is checked with the flag absent
- **THEN** the script exits 0

#### Scenario: The stop check script is protected

- **WHEN** an `fs_write` to `bin/agent-stop-check` and an `execute_bash` call with `echo x > bin/agent-stop-check` are checked with the flag absent
- **THEN** both exit 2

#### Scenario: A tool name with the tool prefix is decided like the bare name

- **WHEN** `tool::smart_relocate` with `sourcePath` `spec/a.rb` and `tool::semantic_rename` with `path` `features/support/env.rb` are checked with the flag absent
- **THEN** both exit 2

#### Scenario: createHook is blocked while the guard is closed

- **WHEN** a `createHook` call is checked with the flag absent, and again with the flag 250 minutes old
- **THEN** both exit 2, the logged reasons are `protected tool, no flag` and `protected tool, flag expired`, and the log lines hold the tool name only, not the payload

#### Scenario: createHook is allowed while the guard is open

- **WHEN** a `createHook` call is checked with a fresh flag
- **THEN** the script exits 0 and logs the reason `protected tool, flag present`

#### Scenario: createHook naming the flag is blocked even when the guard is open

- **WHEN** a `createHook` call whose text argument names the flag is checked with a fresh flag
- **THEN** the script exits 2 and logs the reason `agent touched the flag`

#### Scenario: The hook matcher includes createHook

- **WHEN** the `matcher` of `protect-tests-during-apply` is read from `.kiro/hooks/tdd-guards.json`
- **THEN** it matches `createHook` as a whole tool name, and still matches every tool it matched before

### Requirement: The stop hook runs the check

The hook `full-suite-when-agent-stops` in `.kiro/hooks/tdd-guards.json` SHALL keep its name, its `Stop` trigger, its rvm `source` line and its timeout of 300, and SHALL run `bin/agent-stop-check`. Both scripts SHALL be executable and SHALL use only bash 3.2 syntax and tools that macOS and Linux both have: no `jq` and no GNU-only option.

#### Scenario: The stop hook command is the check

- **WHEN** the hook `full-suite-when-agent-stops` is read from `.kiro/hooks/tdd-guards.json`
- **THEN** its trigger is `Stop`, its timeout is 300, and its command is the rvm `source` line for the version in `.ruby-version` followed by `&& bin/agent-stop-check`

#### Scenario: Both scripts are executable

- **WHEN** the modes of `bin/guard-test-edits` and `bin/agent-stop-check` are read
- **THEN** both are executable and their first line is `#!/usr/bin/env bash`

#### Scenario: The scripts use no jq, GNU-only option or bash 4 syntax

- **WHEN** the text of both scripts is scanned
- **THEN** it holds no `jq`, `stat -c`, `date -d`, `readlink -f`, `sed -r`, `grep -P`, `mapfile`, `readarray`, `declare -A` or `${var,,}` and `${var^^}` case conversion
