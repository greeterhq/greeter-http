## Context

`plan.yml` plans stage and prod on each pull request with the read-only role and
keeps the plan and its JSON on the runner (plan-on-pull-request design.md D8).
The tools come from the base checkout (plan-on-pull-request D5). The change
`plan-policies` is merged and archived. This change uses what it delivered and
adds none of it again: the nine rules in `policy/plan/` (each denial
`<rule-id>: <address>`), and `bin/install-conftest`, which leaves conftest 0.71.1
at `$RUNNER_TEMP/conftest/conftest`. It runs them in each plan job.

The repository is public, and a pull request branch can change `plan.yml`. What a
pull request controls matters as much as what the policies say.

## Goals / Non-goals

Goals: a pull request that plans an unsafe configuration fails its plan check
with a line that names the rule and the resource, and no value from the plan
reaches the log, the summary or the comment.

Non-goals: see proposal.md.

## Decisions

### D1. What is already on main

Delivered by `plan-policies` (specs `plan-policies` and `terraform-stack`), and
not part of this change: the nine rule ids `dynamodb-deletion-protection`,
`dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled`, `kms-key-rotation`,
`log-group-retention`, `log-group-kms-key`, `iam-wildcard-resource`,
`iam-not-action-or-resource` and `iam-admin-managed-policy`; the rule that a
denial message is exactly `<rule-id>: <address>` with no value; and
`bin/install-conftest` with its pinned hash and fixed messages. `bin/tf-check` and
the `Terraform` job already install conftest and run `conftest verify`. This
change only wires them into `plan.yml`. The base of every pull request that
plans after this change already holds `policy/plan/` and `bin/install-conftest`.

### D2. The install step

Per plan job, a step named `Install conftest` with `run: bin/install-conftest`,
no `env`, no `uses`, no `working-directory`, after `hashicorp/setup-terraform` and before
`aws-actions/configure-aws-credentials`, so the download runs with no AWS
credentials in the environment. It has no `working-directory`, so it runs from the workspace root, which is the
base checkout, so a pull request cannot change the script that runs. No step
runs a file under `pr/bin`. The script puts the binary at
`$RUNNER_TEMP/conftest/conftest`, and the policy step calls that path. It does
not rely on `PATH` or on the `$GITHUB_PATH` entry the script also writes.

### D3. The policy step and the gate

`Check the plan against the policies` comes right after the plan step and before
the approval lookup, with the same `if` as the plan step. It has no `env` entry and no `working-directory`;
it uses `GITHUB_WORKSPACE` and `RUNNER_TEMP`, which the runner sets. It prints
nothing. `jq` is `/usr/bin/jq`: on `ubuntu-latest` it is installed there, and
in the sealed tests `PATH` is `/usr/bin:/bin`, so the tests need `/usr/bin/jq`.
In outline:

1. `home="$(mktemp -d)"`. Run
   `env -i PATH=/usr/bin:/bin HOME="${home}" XDG_DATA_HOME="${home}" "${RUNNER_TEMP}/conftest/conftest" test --policy "${GITHUB_WORKSPACE}/policy/plan" --output json "${GITHUB_WORKSPACE}/tmp/plan-<env>.json"`
   with stdout to `tmp/policy-<env>.json` and stderr to `tmp/policy-<env>.err`,
   keeping the exit code (`|| code=$?`, as the plan step does). Then
   `rm -rf "${home}"`.
2. Exit code 0 is `pass`. Exit code 1 is a denial only when `jq` reads the JSON
   and keeps at least one message. A message is kept when the whole string is a
   string of at most 300 characters that matches `\A[a-z][a-z0-9-]*: [ -~]+\z`,
   so a message with a newline is dropped whole and cannot contribute a line.
   The kept messages are sorted bytewise (`LC_ALL=C sort -u`), each once. Every
   other outcome is `error`: an exit code other than 0 or 1 (a missing binary
   is 127), output that is not JSON, no failure, no kept message, a `jq`
   failure. I confirmed with conftest 0.71.1 that a denial exits 1 with JSON on
   stdout, and that a missing policy directory, a missing input and invalid JSON
   each exit 1 with an empty stdout and a message on stderr.
3. Write `tmp/policy-<env>.txt`: `policy: pass`, or one `policy: <kept message>`
   per denial, or `policy: error`. Exit 0.

The step exits 0 on a denial and on an error so the gate still runs and the
comment gets its report. A failing step would stop the job, and `plan.yml`
forbids `if: always()` and `failure()` on plan job steps (plan-on-pull-request,
"A step error fails the job"); without a later step the comment would say "The
plan failed", with no report. A crash of the step itself (an unset variable, a
failed `mktemp`) fails the job as any step does, so no path skips the check.

The gate step keeps its `env` (`APPROVED` only) and its call of
`bin/tf-plan-check`, with the same arguments, whatever the policy result is.
After `bin/tf-plan-check` writes the report file, the gate reads
`tmp/policy-<env>.txt` and classifies it. The file is valid only when it is a
regular file whose lines are one of:

- exactly the one line `policy: pass`;
- one or more lines that each match `^policy: [a-z][a-z0-9-]*: [ -~]+$` and are
  at most 308 characters (8 for `policy: ` plus the 300-character message cap;
  BSD grep on macOS rejects `{1,300}`);
- exactly the one line `policy: error`.

Anything else (the file is absent, is empty, mixes the forms, has a second line
after `policy: pass`, or has a character outside printable ASCII) counts as
`policy: error`, and the gate appends that one line and none of the file's. A
valid file's lines are appended as they are. So the summary, the `report` job
output and the comment hold them, last in the report. The result is a pass only
for the first form.

If `bin/tf-plan-check` exits non-zero, the existing message
`::error::the plan gate of <env> failed; the job summary says why` and its exit
code stand, whatever the policy result is. If it exits 0 and the policy is not a
pass, the gate prints `::error::the policy check of <env> failed; the job summary
says why`, sets its code to 1, and still writes the summary and the output
first. The step still ends with `exit "${gate}"`.

The report is cut to 30000 characters when it is encoded. The policy lines are
last, so a plan with a very long report loses them from the comment first. The
job summary still holds them, and the job fails. I accept this.

### D4. The environment of conftest

Decision of the user. conftest 0.71.1 panics when `HOME` and the XDG variables
are unset (`panic: path in XDG_DATA_HOME is relative`; I reproduced it on macOS
with `env -i PATH=/usr/bin:/bin`, exit 2), because its plugin lookup runs before
any command. With `HOME` set to an empty directory, or `XDG_DATA_HOME` set to
one, it runs and denies as expected. The step therefore passes `PATH`, `HOME` and
`XDG_DATA_HOME`, the last two the same new empty directory from `mktemp -d`, and
nothing else, so no token, no AWS variable and no runner variable reaches
conftest. The directory is removed after the call. I could not run Linux; the
first run on a runner is the check (Open questions 1, and the user task in
`tasks.md` 3.6).

### D5. Where the policies come from

The workspace root is the base commit and `pr/` is the head. The step names
`$GITHUB_WORKSPACE/policy/plan` and nothing under `pr/`. A pull request that
edits `policy/plan/*.rego` changes only `pr/policy/plan`, which no step reads.
`policy/` is not in `RELEVANT_PATHS`, so a pull request that changes only
`policy/` passes both plan checks with a notice; `conftest verify` in the
`Terraform` job is the check of that change.

### D6. What reaches the log, the summary and the comment

The policy step prints nothing. conftest's own output goes to
`tmp/policy-<env>.json` and `.err` on the runner, and nothing uploads them. The
log gets one new line, the fixed `::error::` of the gate when the policy fails.
The summary and the comment get only the `policy:` lines of the result file, in
the three formats of D3. A line holds a rule id (a constant of the base policy)
and an address (a Terraform address, which can hold a `for_each` key; the pattern
allows only printable ASCII and caps the length). No attribute value is in a
message (`plan-policies`, "A rule denies only a known value and names no value").
The result file is written by the policy step and read by the gate, and the gate
re-checks every line, so a malformed file cannot put other text in the report.

### D7. The `policy:` lines

Accepted by the user: `policy: pass` for a pass, one
`policy: <rule-id>: <address>` per denial, and `policy: error` when conftest
could not run or the result is missing. These are the only output line formats.

### D8. Existing examples that change

Only these existing files under `spec/` change. Each change is required by a
modified scenario, not made to turn a red test green. The user opens the test
guard for them; the agent does not touch it.

- `spec/workflows/plan_workflow_spec.rb`, the example for
  `steps-run-in-the-decided-order` (line 132): it asserts
  `steps.size == order.size` (line 142), so the two new steps fail it. It adds
  the two step indexes in the order of the modified scenario.
- `spec/workflows/plan_workflow_steps_spec.rb`, the gate examples (the
  `the-summary-shows-only-the-gate-report` example at line 423, and the examples
  that call `run_step(steps[gate_index(steps)], ...)`, line 88): the gate now
  reads `tmp/policy-<env>.txt`, and fails when it is missing. Three examples
  run the gate step and get a policy file holding `policy: pass`:
  `the-summary-shows-only-the-gate-report` (red now),
  `the-report-reaches-the-comment-job-as-one-base64-line` (its expected decoded
  report gains a newline and `policy: pass`) and
  `the-gate-gets-the-flag-only-from-the-approval-step`. The last two pass today
  and would go red once the gate reads the file.

## Risks

- A policy-step bug that makes every run `error` fails both required checks on
  every pull request that plans. The scenarios for `error` and the first run on
  a runner (Open questions 1, `tasks.md` 3.6) are the guard.
- The rules judge the whole planned configuration. If a real plan denies a
  resource, the denial is real, and this change's own pull request cannot merge
  until the configuration or the policy is fixed in its own change.
- The tests build plan JSON by hand. Only a real `terraform show -json` of stage
  and prod proves the rules read the real shape, which is why `tasks.md` 3.6 is
  a required user task.
- The policy check is not a boundary against a hostile author. It guards against
  mistakes by trusted authors. Forks are refused, but a branch in this repository
  can edit `plan.yml`, and the plan runs the head's configuration, so the
  boundary is review on `main`.

## Open questions

1. **Does conftest run on the runner with only `PATH`, `HOME` and
   `XDG_DATA_HOME`?** I could run only macOS. The first plan job that runs the
   policy step shows it; a `policy: error` line in the report is the symptom.
