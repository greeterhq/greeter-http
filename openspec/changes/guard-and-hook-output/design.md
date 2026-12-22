## Context

What exists today, read from the repository:

- `bin/guard-test-edits` is one bash script with one mode. It reads a JSON payload on
  stdin, decides from the tool name and its path arguments, logs every decision to
  `tmp/guard.log` and exits 0 (allow) or 2 (block). The flag `tmp/allow-test-edits`
  counts as open when `[ -f "$FLAG" ]`, whatever its age. The user's shell function
  `tests-open` (in `~/.bashrc`, outside this repository) creates it with `touch`, so
  a fresh `tests-open` always gives a fresh modification time.
- The protected paths live in the variable `PROT_DIRS`: `spec/`, `features/`,
  `infra/terraform/<root>/tests/`, `.kiro/hooks/` and `bin/guard-test-edits`. File
  tools match it as `(^|/)(PROT_DIRS)`. Shell writes match it behind a non-name
  character (`PRE`).
- `.kiro/hooks/tdd-guards.json` runs the guard on `PreToolUse` for
  `fs_write|str_replace|fs_append|delete_file|smart_relocate|semantic_rename|execute_bash|run_command`.
  The `Stop` hook `full-suite-when-agent-stops` runs
  `bundle exec rspec && bundle exec cucumber && openspec validate --all --strict --no-interactive`
  with timeout 300 and no description. `.rspec` selects the documentation format, so
  a passing run prints 1785 lines in 123 seconds.
- `spec/bin/guard_test_edits_spec.rb` runs a copy of the guard in a temporary
  directory (no git) against a table of cases and checks the hook file. Nothing else
  in `spec/`, `features/` or the workflows reads `bin/guard-test-edits`, the hook
  file or the Stop hook.
- `spec/trace_check_spec.rb` runs the trace check on the real repository, including
  the specs of changes that are not archived. Until every scenario below has a tagged
  example, that check is red. That is expected for the red-tests step and needs no
  action beyond group 1 of tasks.md.
- `openspec validate --all --strict --no-interactive` prints
  `Totals: 25 passed, 0 failed (25 items)` at the end (openspec 1.14.1).

Measured on Kiro 1.7.54 with the guard closed: `fs_write` into `spec/` is blocked,
also from a sub-agent; `cd spec && echo probe > file` and `ruby /tmp/script.rb` (a
script that writes under `spec/`) are not blocked. The guard was left open overnight
once and the agent then wrote a spec before it was meant to.

## Goals / Non-Goals

**Goals:** a change to a protected file while the guard is closed is always reported
at the end of the turn; the guard cannot stay open unnoticed; the full-suite hook
prints a short result.

**Non-Goals:** see proposal.md. Also out of scope: blocking shell writes before they
happen. A heuristic over shell text cannot see what a script does (measured above),
so this change reports the result at the end of the turn instead.

## Decisions

### D1. The opening of the guard expires

The flag is open only when it is a regular file, not a symlink
(`[ -f "$FLAG" ] && [ ! -L "$FLAG" ]`), and `find "$FLAG" -mmin -240` prints it. A
symlink counts as an absent flag (S4). `find -mmin` works on macOS and Linux; `stat` and `date` options differ,
so they are not used. An expired flag counts as closed:

- file tools: log reason `protected path, flag expired`, exit 2;
- shell writes: log reason `shell write to protected path, flag expired`, exit 2;
- the message is `Blocked: the guard was opened more than 240 minutes ago and has
  expired. The user must run tests-open again.` The existing message for an absent
  flag is unchanged.

The existing reasons `protected path, flag present`, `protected path, no flag`,
`shell write to protected path, flag present` and
`shell write to protected path, no flag` are unchanged. The script never deletes,
touches or rewrites the flag. `tests-open` is not changed; because it uses `touch`,
running it again renews the 240 minutes.

macOS `find` rounds the age up to a whole minute, so there the opening can end up to one minute
early. Tests use 230 and 250 minutes, so a second that passes during a test changes nothing.

### D2. `bin/guard-test-edits --changed`

The first lines of the script look at `$1`. With `--changed` the script never runs
`cat`, so it does not wait for stdin. Any other argument, or none, is hook mode as
today.

`PROT_DIRS` stays the only definition of the protected paths. Both modes use it,
so a path is protected in hook mode exactly when `--changed` lists it. D4 adds two
entries to it.

Steps: `cd` to the repository root as the script already does; run
`git --no-optional-locks -c core.fsmonitor=false status --porcelain=v1 -z --no-renames -uall` (S3; without the option, the check could hold the index lock while the user commits) into a temporary file (so that
git's exit status is kept and NUL bytes survive); on a non-zero exit print
`guard-test-edits: git status failed` on stderr and exit 1; otherwise read the file
with `read -r -d ''` (bash 3.2 has it), drop the two status characters and the space
from each entry, drop the paths that do not match `(^|/)(PROT_DIRS)`, print the
others with control characters replaced by `?` (S1) and exit 0. Matching uses the
raw path; only printing is sanitized.
`--no-renames` makes a rename two entries (the old path deleted, the new path added),
`-uall` lists every file in a new directory, and `-z` keeps a path with a space whole.

No baseline is saved. The red tests are committed before the guard is closed
(`test(<change>): red`), so a change that git sees after that commit is a change made
while the guard was closed or later.

### D3. `bin/agent-stop-check`

The script `cd`s to the repository root like the guard, then does three things in
this order.

**Guard check.** It defines the same flag path and the same 240 minutes as the guard
(a duplicate on purpose, see Risks) and decides open, expired or absent. It runs
`bin/guard-test-edits --changed` into a temporary file.

| Guard | `--changed` | Result |
|---|---|---|
| closed or expired | paths | violation |
| closed or expired | no paths | nothing |
| any | exits 1 | failure: first line `Guard: the changed protected paths could not be listed (git failed). Tell the user.` |
| open | any | one line, no paths |

The open line is `Guard open: about N minutes left.`, with N from
`240 - n` where `n` is the smallest number from 1 to 240 for which
`find "$FLAG" -mmin -n` finds the flag, searched by bisection (8 calls). This is
within two minutes of the true value and uses no `stat` or `date` arithmetic. It is
printed whenever the guard is open, with or without changes, because the point is
that an open guard is noticed.

The violation block is:

```
Guard: 15 protected paths changed while the guard was closed or expired.
  spec/a_spec.rb
  ...
  and 5 more
Do not undo these changes. Report them to the user.
```

The violation block, or the git failure line, is printed on stderr before the suite starts, so a
hook that Kiro stops at its timeout has already reported it.

It never prints the flag's file name, and the failure text above does not either.
The open-guard line is `Guard open: about N minutes left. Mention it to the user.`
(S7). Before anything is printed, a path or an output line goes through
`LC_ALL=C tr '\000-\037\177' '?'`, which replaces control bytes and leaves UTF-8
text such as `✗` whole, and is printed with `printf '%s\n'` only (S1). The script
starts with `umask 077` (S5). After the guard check it refuses to continue when
`tmp` or `tmp/agent-stop-check` is a symlink: it prints
`tmp/agent-stop-check is a symlink; refusing to write through it`, runs no command
and exits 1 (S4). It runs `git` only through `bin/guard-test-edits --changed`.

**Suite.** Whatever the guard check found, it runs in order `bundle exec rspec`,
`bundle exec cucumber` and `openspec validate --all --strict --no-interactive`, with
no added option, and stops at the first failure. Each command's stdout and stderr go
to `tmp/agent-stop-check/<name>.txt` (`rspec.txt`, `cucumber.txt`, `openspec.txt`).
The script does `mkdir -p`, creates `mktemp "$dir/<name>.txt.XXXXXX"` in the same
directory, runs the command into it, and `mv`s it to the final name when the command
ends, so a concurrent run never reads or writes a half-mixed file; the rename is
atomic on one file system. A `trap` on `EXIT INT TERM` removes a temporary file the
script still owns. `.rspec` and the formatters are not touched.

How each command is read:

| Command | Totals line | Failing items |
|---|---|---|
| rspec | last line matching `^[0-9]+ examples?, ` | lines matching `^rspec '?\./` (rspec quotes ids such as `'./spec/a_spec.rb[1:2]'` in some shells) |
| cucumber | last line matching `^[0-9]+ scenarios?( |$)` | lines starting `cucumber ` |
| openspec | last line starting `Totals: ` | lines starting `✗` |

**Result.**

- Success (no violation, three commands pass): exit 0. On stdout, the open-guard line
  if the guard is open, then
  `Passed: rspec <totals> | cucumber <totals> | openspec <totals>`, where the openspec
  totals have `Totals: ` removed. stderr is empty.
- Violation or failure: exit 1 (not the command's own status). Everything goes to
  stderr, in this order: the violation block or the git failure line (already printed), the
  open-guard line, then for a failed command:

  ```
  rspec failed: 30 examples, 15 failures
  Full output: tmp/agent-stop-check/rspec.txt
    rspec ./spec/a_spec.rb:1 # ...
    ...
    and 5 more
  ```

  The path comes before the list so that a cut never removes it. With no totals line
  the first line is `cucumber failed, no totals line. Last 10 lines:` and the items
  are the last 10 lines of the output. With a totals line but no failing item (rspec prints none
  for a load error), the last 10 lines follow the path. A violation with a passing suite prints the
  violation block and then the `Passed:` line, so the agent sees both.
- Every list is cut to 10 entries, followed by `and N more` when entries are left out. The
  violation block is at most 13 lines and the rest at most 15, so both fit the limits.
- Every failing item, path or output line is cut to 100 characters, any other line
  to 200 (`LC_ALL=C cut -c`, because macOS `cut` stops at a byte that is not valid UTF-8). As a
  last guard the text after the violation block goes through `head -n 26` and `head -c 1700`.
  A test proves the limits with 150-character paths and a 300-character totals line. `LC_ALL`
  is set for single commands only, never for the suite.

The text after the violation block is built in a temporary file and printed once.

### D4. Protected paths and tools in `bin/guard-test-edits`

- `PROT_DIRS` gains `bin/agent-stop-check` and
  `policy/([^/]+/)*[^/]*_test\.rego`. The Rego part has no end anchor, because shell
  patterns embed `PROT_DIRS` in the middle of a larger expression; a name such as
  `a_test.rego.bak` is therefore also protected. Other `.rego` files stay writable.
- In the file-tool arm, before any other check: when a path argument contains a
  backslash, block with the reason `escaped path`, flag or no flag (S2). The text
  match reads raw JSON, so `spec\/a.rb` or `\u0073pec/a.rb` would pass it. No real
  path has a backslash on macOS or Linux.
- Before the `case`, `tool=${tool#tool::}`. So `tool::smart_relocate` and
  `tool::semantic_rename` are decided like the bare names. The log records the
  stripped name.
- A new `createHook` arm. If the payload names the flag anywhere, block with the
  existing flag message and the reason `agent touched the flag` (open or not). Else
  if the guard is open, allow with `protected tool, flag present`; if the flag is
  expired, block with `protected tool, flag expired`; otherwise block with
  `protected tool, no flag`. The decision uses the tool name alone because the path
  argument of `createHook` is not known. The log target is `-`, never the payload,
  which holds hook text (S6). `createHook` is added to the `matcher`.
- No shell pattern is added or changed. The header comment of the script says so:
  shell writes, including a script that writes under `spec/`, are caught at the end of
  the turn by `bin/agent-stop-check`, not before they happen.

### D5. Portability and docs

Both scripts are `#!/usr/bin/env bash`, work on macOS bash 3.2 and Linux bash 5, and
use no `jq`, no `stat -c`/`stat -f`, no `date -d`, no `readlink -f`, no `sed -r`, no
`grep -P`, no `mapfile`/`readarray`, no associative arrays and no `${var,,}` or
`${var^^}`. They use `find -mmin`, `mktemp` with a template, `cut`, `head`, `tail`,
`grep -E`, `sed -E` and `git`, which both systems have.

Docs, one or two sentences each:

- Header comment of `bin/guard-test-edits`: the opening expires after 240 minutes;
  `--changed` exists; the protected paths now include the stop check and Rego tests;
  shell writes are caught at the end of the turn by `bin/agent-stop-check`.
- Hook `protect-tests-during-apply`: description mentions the expiry and `createHook`.
  Hook `full-suite-when-agent-stops` gets a description: it reports protected changes
  made while the guard was closed, runs the suite and prints a short result. Its
  command becomes `source "$HOME/.rvm/environments/ruby-3.3.14" && bin/agent-stop-check`
  (the same `source` line as today); name, trigger and timeout 300 stay.
- `.kiro/steering/testing-discipline.md`: a `Guard:` line from the end-of-turn check
  must be reported to the user and the change must never be undone; the user's
  opening of the guard expires after 240 minutes and then needs `tests-open` again.

### Purpose of the main spec

The delta spec carries this Purpose, as the other delta specs do, so the main spec
gets it when the change is archived: "Keeps the agent from changing tests and hook
configuration without the user's knowledge. The user's opening of the test guard
expires, a protected change made while the guard was closed is always reported at the
end of the turn, and the end-of-turn hook prints a short result instead of the full
suite output."

### Test design

The tests run copies of both scripts in a temporary git repository, never the real
suite and never the real flag.

- `spec/support/guard_sandbox.rb` builds the repository: `git init`, a `.gitignore`
  with `tmp/`, copies of `bin/guard-test-edits` and `bin/agent-stop-check`, an initial
  commit (the copies are protected paths, so they must be committed or `--changed`
  lists them). Git runs with `-c commit.gpgsign=false`, an identity given with `-c`
  that is not an email address, and `GIT_CONFIG_GLOBAL` and `GIT_CONFIG_NOSYSTEM`
  pointing at nothing, so the user's git configuration cannot change a result.
- A stub directory first on `PATH` holds `bundle` and `openspec` (and, in the git
  failure scenarios, `git`). A stub appends its arguments to a log, prints a canned
  output and exits with a canned status, both read from files in the stub directory.
  The real `rspec`, `cucumber` and `openspec` never run.
- The age of the flag is set with `File.utime`; no test waits.
- Scripts are started as `bash <path>` so that a missing script is an exit status of
  127 (an expectation failure) and not an exception in the test.
- Stubbed output copies the real formats: the rspec totals line and `rspec ./` lines,
  cucumber's `N scenarios (...)` and `cucumber features/...` lines, and
  `Totals: ...` for openspec.

No existing example must change. `spec/bin/guard_test_edits_spec.rb` stays untouched
and must pass unchanged: it proves that the hook mode decisions that existed before
are the same. The new behavior lives in new files.

## Security considerations

Review against `.kiro/steering/security-review.md`. Not applicable: the OWASP API
checks, input reflection and error leakage of the HTTP handler, IAM scope, dependency
confusion on greeter-core and GitHub App tokens, because this change touches no
handler, no AWS resource, no workflow and no dependency. It sends no traffic to a
deployed stage (so the `X-Greeter-Synthetic` rule does not apply), reads no secret
and adds no telemetry. What is left is the trust boundary the change creates: the
agent can influence file names, test output, repository files and git configuration,
and two scripts read them outside the agent's own tool calls (the Stop hook) and
print the result to the agent.

S2 and S9 were checked by running a copy of the current `bin/guard-test-edits` under
`/tmp` on six payloads (the repository's log was not touched). The other findings are
reasoned from git, shell and filesystem behavior and are not run here; the new tests
prove each fix.

| # | Finding | Severity | Handling |
|---|---|---|---|
| S1 | A file name or a line of test output printed in the report can hold a newline plus a forged line (`Guard open: ...`), terminal escape sequences, shell syntax or text written to steer the agent. The report is read by the agent. | Medium | Fixed in this change: control characters become `?`, text is printed with `printf '%s'` only, never `eval` or a format string, and every expansion is quoted (D2, D3, requirement "Printed paths and output lines are plain text"). Text that only reads like an instruction stays possible and is cut to 100 characters, indented under a fixed header; the agent must treat it as data. |
| S2 | The guard matches paths in raw JSON text. `spec\/a_spec.rb` and `\u0073pec/a_spec.rb` are allowed today with the flag absent (checked: both exit 0 and log `unprotected path`). The same trick would hide the flag's name from the check that blocks it. Whether Kiro sends such escapes is not known. | High if Kiro forwards raw escapes, none if it normalizes | Fixed in this change: a file-tool path with a backslash is blocked, flag or no flag, reason `escaped path` (D4). The shell arm already blocks any command that names the flag by text, and a JSON escape in a command cannot hide it because the shell does not decode JSON. |
| S3 | `git status` run by the Stop hook reads `.git/config`, which the agent can edit (`.git/` is not protected). `core.fsmonitor` can run a command outside the agent's tool calls and can return "nothing changed". | High | Fixed in this change: `git -c core.fsmonitor=false status ...` (D2). Other settings that hide changes are S8. |
| S4 | A symlink at the flag path, at `tmp`, or at `tmp/agent-stop-check` is followed by `[ -f ]`, `mktemp` and `mv`, so the script could read a flag from elsewhere or write test output into `spec/`, `.kiro/hooks/` or another directory. `find` on a symlink reads the link's own time, not its target's. | Medium | Fixed in this change: a symlink flag counts as absent (D1); the stop check refuses a symlinked `tmp` or `tmp/agent-stop-check` and runs nothing (D3). |
| S5 | The output files hold the full output of the suite, which can hold guest names from fixtures or secrets that a failing test prints. They are written in `tmp/`, which git ignores, and the report prints at most 100 characters of a line. | Low | Fixed in this change: `umask 077` gives mode 700 and 600. The files are overwritten by the next run and are not uploaded anywhere. |
| S6 | The guard log records a target for each decision. For `createHook` the payload is the hook text and could be logged in full. | Low | Fixed in this change: the log target for `createHook` is `-` (D4). |
| S7 | The agent can create or renew the flag with a script (`ruby script.rb` that touches it): the measured shell bypass applies to the flag too, because the guard sees only that a command names it, not what a script does. The 240 minutes then do not hold. Nothing can tell this flag from the user's, since both run as the same user. | Medium, residual | Detected, not prevented: the stop check prints `Guard open` on every turn and tells the agent to mention it to the user, so a guard that the user did not open shows up at the end of the turn. A real prevention needs a permission the agent's user does not have, and is out of scope. |
| S8 | `--changed` can be made blind. (a) Ignore rules: the agent can add `spec/` files to `.gitignore` or `.git/info/exclude` (neither is protected), and a new file under `spec/` is then not listed. (b) `git commit` or `git update-index --assume-unchanged` / `--skip-worktree` hides a change from `git status`. | Medium, residual | Not changed. Each fix goes beyond what was specified: (a) add `--ignored` to the git command and keep only protected paths, which differs from the command given; (b) record `HEAD` at each Stop and report protected paths changed between two Stops (a baseline, which was ruled out); also report a change to `.gitignore` or `.git/info/exclude`. Accepted by the user on 2026-12-22: the user reviews every diff and commit, and the agent never commits. |
| S9 | The guard fails open for a tool name it does not know: `tool::fs_write` is allowed today (checked), as are `FS_WRITE` and `createHook`. D4 strips `tool::` and blocks `createHook`; any other prefix or spelling of a protected tool, and any MCP tool that writes files and is not in the matcher (`create_artifact`, the DynamoDB generators, `source_db_analyzer` and the like), is still allowed before it runs. | Medium, residual | Partly handled: the end-of-turn check lists a protected change whichever tool made it. Not changed: matching every `prefix::name` and any letter case is wider than asked. Accepted by the user on 2026-12-22. |
| S10 | The set of protected paths leaves out files that decide what the Stop hook runs or what the agent is told: `.rspec`, `Gemfile`, `.gitignore`, `.git/`, `.kiro/steering/`, `openspec/config.yaml`. The agent can edit them freely, for example a `--require` in `.rspec` runs code inside the Stop hook. | Low to medium, residual | Not changed. The protected paths are the list the user gave. Adding paths is one line in `PROT_DIRS`; accepted by the user on 2026-12-22, because changes often edit these files and the diff review shows them. |
| S11 | `tmp/guard.log` stores up to 160 characters of each shell command and the path of each file call, unsanitized. A tab or newline in a command forges a log row. | Low, existing | Not changed here: it is the existing audit log and the stop check does not read it. |

No finding is blocking. S1 to S6 are fixed by tasks 1.2 to 1.7 and 2.1 to 2.6 below.
S7 is handled by detection. S8 to S10 are accepted; S11 is existing behavior.

## Limits

- `--changed` compares with `HEAD` through `git status`. A protected change that was
  committed is not seen.
- It does not see files that git ignores, for example anything under `tmp/` or a path
  listed in `.gitignore`.
- The check runs only when Kiro runs the `Stop` hook. A turn that never ends, a Kiro
  crash or a hook that does not run reports nothing.
- A path with a control character in it is printed with `?` in its place, so it
  cannot be copied back literally from the report (S1).
- A flag with a modification time in the future counts as open, because `find
  -mmin -240` finds it. A changed system clock can do this.
- The end-of-turn report says what changed, not who changed it. A change by the user
  with the guard closed is reported too.

## Risks

- The flag path and the 240 minutes are defined in both scripts. If they drift, the
  stop check and the guard disagree. A test covers the boundary in each script (230
  and 250 minutes) so a one-sided change fails. A shared mode (`--state`) would remove
  the duplicate, at the price of one more mode that nobody asked for.
- The shape of Kiro's `Stop` hook is not verified here: whether stdout of an exit 0
  and stderr of an exit 1 reach the agent, and whether exit 1 is treated as a failure
  to show. The user chose exit 1 and stderr. Task 3.5 asks the user to look at one real
  Stop hook result in Kiro and say whether it reached the agent; the agent does not
  read hook output.
- The `✗` marker for failing openspec items is an assumption from `openspec 1.14.1`;
  task 3.4 checks it against a copy of the repository's `openspec/` in `/tmp`. When
  it is wrong, the marker in D3 and the scenario are changed before the change is
  archived.
- While tasks group 1 is not done, `spec/trace_check_spec.rb` is red because the new
  scenarios have no tagged example. That is the expected red state.

## Open questions

None. Answers of 2026-12-22:

1. Kiro's documentation says stdout reaches the agent on exit 0 and stderr on any other exit. Task 3.5 still looks at one real run.
2. What the matcher sees for `tool::` names is unknown. The end-of-turn check covers such a write.
3. The failure marker was seen with openspec 2.4.2, on stderr. Task 3.4 checks the installed version.
4. The open-guard line prints on every turn, with or without changes.
5. A flag with a time in the future counts as open. Accepted.
6. S8, S9 and S10: no change. The guard stops mistakes; it is not a sandbox.
