# Tasks

## 1. Red tests

Nothing here edits `plan.yml`, `cd.yml`, `drift.yml`, `bin/`, `policy/` or an
existing file under `spec/` or `features/`. Every file below is new. If the test
guard blocks creating one, stop and tell the user; do not touch the guard, and do
not create, delete or name `tmp/allow-test-edits`.

Write every test first and show each one red for the right reason (a missing
file or job, a missing step, or an expectation failure, not a syntax error). Each
RSpec example carries `requirement:` and `scenario:` metadata with the slugs
below as string literals (not constants, variables or interpolations), one
example per scenario. Requirement slugs:

- `r1` = `apply-runs-only-on-a-push-to-main-that-changes-a-relevant-path`
- `r2` = `stage-applies-first-and-prod-applies-after-it-each-in-its-own-environment`
- `r3` = `a-run-applies-only-the-pull-request-that-merged-its-commit-on-the-first-attempt`
- `r4` = `the-merged-tree-must-equal-the-pull-request-head-tree-and-keep-the-workflow-and-lock-file`
- `r5` = `the-merge-plan-is-made-as-plan-yml-makes-it-and-goes-only-to-files`
- `r6` = `the-stateful-destroy-gate-and-the-policy-check-pass-before-any-apply`
- `r7` = `the-merge-plan-digest-must-equal-the-digest-the-pull-request-was-reviewed-with`
- `r8` = `the-saved-plan-is-applied-last-and-an-empty-plan-applies-nothing`
- `r9` = `applies-queue-in-their-own-group-that-no-other-workflow-shares`
- `r10` = `the-runbook-explains-apply-on-merge-and-its-recovery`

No test reaches the network, AWS, GitHub or Docker. Step bodies run sealed as
`spec/support/plan_step_runner.rb` does: `unsetenv_others`, a `PATH` of the stub
directory then `/usr/bin:/bin`, a temporary `HOME` and workspace, a temporary
`GITHUB_OUTPUT` and `GITHUB_STEP_SUMMARY`, and only the step's own `env`. Steps
are found by what they run. The new support file reads `spec/support/plan_workflow.rb`,
`plan_step_runner.rb` and `policy_step_runner.rb` and does not edit them.

- [x] 1.1 `spec/workflows/apply_workflow_spec.rb` (static reads of
  `.github/workflows/apply.yml` and `plan.yml`; verify: each example fails with
  "apply.yml is missing" except the `plan.yml` format example, which passes
  already because the format exists).
  - `r1` / `the-only-trigger-is-a-push-to-main`
  - `r1` / `the-paths-equal-the-relevant-paths-of-plan-yml`
  - `r2` / `the-jobs-are-named-ordered-and-tied-to-environments`
  - `r2` / `permissions-are-the-four-and-no-job-widens-them`
  - `r2` / `actions-are-pinned-and-checkouts-keep-no-credentials` (runs
    `bin/check-action-pins` on the file)
  - `r6` / `the-tools-and-policies-come-from-the-commit-before-the-merge` (also:
    the step that checks `github.event.before`, found by its `env` passing
    `${{ github.event.before }}` and its `run` testing for 40 lowercase hex
    characters, comes before the checkout into the workspace root, which comes
    before the checkout into `merge/` because a checkout into the root cleans it,
    and both come before the lookup and tree steps; run sealed for stage and prod,
    a valid value exits 0, and 40 zeros, an empty value, uppercase hex, 39 or 41
    characters and a value that is not hex each exit 1 with a fixed `::error::`
    line that does not print the value)
  - `r7` / `plan-yml-writes-the-format-the-digest-check-reads` (each section holds
    its `plan-digest:` line; the `policy:` lines may follow it)
  - `r9` / `the-group-is-its-own-and-never-cancels-a-running-apply`
- [x] 1.2 `spec/workflows/apply_lookup_steps_spec.rb` with the new support file
  `spec/support/apply_step_runner.rb` (runs a named step of a named apply job
  sealed, once for stage and once for prod) and the stubs in
  `spec/fixtures/apply/bin/` (`gh`, `terraform`, `conftest`; each logs its
  arguments to a file and prints what variables name, and the `gh` stub prints a
  marker on stderr on failure; also a `sleep` stub that logs its argument and
  returns at once, so no test waits). Verify: each example is red because
  `apply.yml` has no such step.
  - `r3` / `exactly-one-matching-merged-pull-request-continues` (also: the first
    two lookups list none, the third lists the match, and the log shows 3 lookups
    and two `sleep 10` calls)
  - `r3` / `no-match-or-more-than-one-fails` (a merged pull request with another
    base, and the marker from `gh`'s stderr must not appear; when none ever
    matches, or `gh` always fails, exactly 5 lookups and 4 `sleep 10` calls; two
    matches fail at the first lookup with no `sleep`)
  - `r3` / `a-re-run-applies-nothing`
  - `r4` / `equal-trees-continue`
  - `r4` / `different-or-unreadable-trees-fail`
  - `r4` / `a-changed-workflow-or-lock-file-fails`
- [x] 1.3 `spec/workflows/apply_plan_step_spec.rb`.
  - `r5` / `the-plan-call-has-the-decided-arguments` (the logged `plan` call has
    `-chdir=merge/infra/terraform/greeter-http`; the stub also logs the `init`,
    `output` and `show` calls, and each has the same `-chdir`)
  - `r5` / `a-failed-plan-logs-only-error-lines`
  - `r5` / `masked-values-and-files-for-init-state-read-and-package` (an ARN and a
    12-digit number are masked; no `run` body sets `-x` or `TF_LOG`)
- [x] 1.4 `spec/workflows/apply_gate_steps_spec.rb`. It also pins that the
  policy step's `run` body equals the one in `plan.yml` (design.md Risks), that
  step exits 0 on a denial as in `plan.yml`, and that the steps run in the order of
  design.md D6: approval lookup, stateful-destroy gate, policy step, policy result
  step, digest check, empty-plan check, apply. The policy result step is separate,
  reads `tmp/policy-<env>.txt` and fails on anything but `policy: pass`.
  - `r6` / `the-approval-is-looked-up-again-for-the-merged-pull-request` (for stage
    and prod, with two actors that have different logins and their own permission
    answers, an admin and a writer, and `merged_at` at 10:00: an admin before
    `merged_at` passes the flag; an admin after `merged_at`, a writer, and no label
    do not; an admin who added the label, removed it, and a writer who added it
    again, all before `merged_at`, does not (the last labeler counts); a writer who
    added it, removed it, and an admin who added it again does; a failing events
    lookup and a failing permission lookup do not. In every case the approval step
    exits 0 and the gate runs)
  - `r6` / `a-denied-plan-or-a-failed-gate-applies-nothing` (runs the gate, the
    policy step and the policy result step: a `tf-plan-check` exit 1 stops before
    the policy step; a denial, `policy: error` or a missing, empty or malformed
    result file fails the result step; only `policy: pass` continues)
  - `r7` / `equal-digest-and-head-sha-pass`
  - `r7` / `a-mismatch-or-a-missing-piece-fails` (two marker comments, two digest
    lines, a malformed digest; the comment text never reaches the output)
- [x] 1.5 `spec/workflows/apply_step_spec.rb` (the empty-plan check, the apply and
  the summary line).
  - `r8` / `a-passing-plan-is-applied-and-summarised` (the logged `apply` call has
    `-chdir=merge/infra/terraform/greeter-http`)
  - `r8` / `an-empty-plan-writes-a-notice-and-applies-nothing`
  - `r8` / `a-failed-apply-logs-only-error-lines` (an ARN and a 12-digit number
    are masked)
- [x] 1.6 `spec/docs/apply_on_merge_runbook_spec.rb`, reading
  `docs/runbooks/adopt-terraform.md` as text with its own copies of the small
  helpers, as `spec/docs/policy_on_pull_request_runbook_spec.rb` does.
  - `r10` / `the-section-names-the-gates-and-the-approval-of-prod`
  - `r10` / `the-section-explains-recovery-and-a-missing-permission`
  - `r10` / `the-section-holds-no-email-address-secret-or-token`
- [x] 1.7 Run the six files and show each example red for the right reason, with
  output redirected to a file under `/tmp` and read from there. Run
  `bundle exec rubocop` on the new Ruby files. Verify: 27 examples, one per
  scenario of `specs/apply-on-merge/spec.md`.

## 2. Implementation

The agent writes only `.github/workflows/apply.yml` here. It does not edit
`plan.yml`, `cd.yml`, `drift.yml`, `cost.yml`, `ci.yml`, `bin/`, `policy/`, the
shared root, the greeter-http root or `lib/`. It runs no `aws`, `terraform plan`,
`terraform apply`, `terraform import`, `sam`, `gh` or `pinact`, does not edit
`.talismanrc`, and does not commit. In every `run` body, values from the API, the
event or a comment arrive only through `env`, never through `${{ }}`, and are
validated before use (design.md S1).

- [ ] 2.1 Create `apply.yml` with the header comment, trigger, `permissions`,
  `concurrency`, `env` and jobs `apply-stage` and `apply-prod` (design.md D1, D2,
  D8), the two jobs equal after the environment name is replaced by a placeholder.
  Verify: the examples of 1.1 other than the tools one pass.
- [ ] 2.2 Add each job's steps in this order, before any AWS credential exists
  (design.md D2 to D4, S2, S3, S4, S6): check `github.event.before` is 40 hex and
  not all zeros (a step whose `env` passes `${{ github.event.before }}`, with a
  fixed `::error::` line that does not print it); check out `github.event.before`
  into the workspace root first, because a checkout into the root cleans it, then
  `github.sha` into `merge/`, both with `persist-credentials: false`; the merged
  pull request lookup (first attempt only; merged, base `main`,
  `merge_commit_sha` equal to `github.sha`; exactly one; `gh` stderr to a file; fixed
  messages; at most 5 tries, `sleep 10` between tries and none after the last; a try
  that lists no match, or where `gh` fails, is retried; two matches fail at once);
  the tree check (head and merge trees, and `cmp` of `apply.yml` and the
  lock file against `before`); Ruby and Terraform setup; `bin/install-conftest`;
  the approval lookup (label last added by an admin or maintainer, at a time not
  after `merged_at`). Verify: the examples of 1.2 and the tools example of 1.1 pass.
- [ ] 2.3 Add the steps from the credentials onward (design.md D5 to D7, S1, S5):
  `aws-actions/configure-aws-credentials`, `terraform init`, the read of
  `release_tag`, `bin/package-lambda`, the plan and its JSON, then the gates in the
  order of design.md D6 and the spec: the stateful-destroy gate
  (`bin/tf-plan-check`), the policy step, a separate policy result step, the digest
  check (exactly one marker comment by the bot, strict parse, nothing from the
  comment printed), the empty-plan check, the apply and the summary line. The
  policy step's `run` body is copied from `plan.yml` and exits 0 as there; the
  policy result step classifies `tmp/policy-<env>.txt` and fails on anything but
  `policy: pass`. Every `terraform` command uses
  `-chdir=merge/infra/terraform/greeter-http`. Output of every one of these commands goes to a file under `tmp/`;
  a failure prints only `Error:` lines with each ARN and 12-digit number masked,
  cut to 300 characters between `::stop-commands::` markers. Copy the policy
  step's `run` body from `plan.yml` unchanged. Verify: the examples of 1.3, 1.4
  and 1.5 pass.
- [ ] 2.4 Run `bin/check-action-pins .github/workflows/apply.yml` and expect exit
  0 with no output, and run the three existing specs that read every workflow
  (`spec/workflows/security_ci_spec.rb`, `cost_token_spec.rb`,
  `workflow_secret_use_spec.rb`) and expect them green. If one fails because
  `apply.yml` exists, stop and say so; do not edit it.

## 3. Runbook

- [ ] 3.1 Add the section "Apply on merge" to `docs/runbooks/adopt-terraform.md`
  after "Policy on pull request". It covers: what runs on a merge and the order
  (stage, then prod); the three gates in order and what each failure line means;
  the approval of prod by the reviewer of the `prod` environment, and that later
  merges queue behind a run waiting for it (design.md D8); that a Terraform pull
  request planned while an earlier apply is still running or waiting for the prod
  approval can fail its digest check after it merges, so the maintainer lets the
  earlier apply finish, updates the pull request's branch so it is planned again,
  and only then merges (D8); that "prevent self-review" on `prod` and a required
  review rule stay off while there is one maintainer, because the first would block
  every prod apply of the maintainer's own merge and the second every pull request,
  that the prod approval is a deliberate pause and not a second person's review, and
  that both settings should be turned on when a second maintainer joins (S8); recovery after a digest
  mismatch or a failed gate (nothing applied; a new pull request that touches the
  Terraform applies when it merges; design.md D10); that a re-run applies nothing
  (S6); that a merge that changes `apply.yml` or the lock file applies nothing, so
  such a change goes in its own pull request first (S3); that a label added after
  the merge is ignored (S4); that the plan comment can be forged by anyone with
  write access, so write access stays small (S1); that a merge queue makes every run
  fail closed (S2); that a change the CD roles lack permission for fails at the
  apply and is fixed by an IAM change in `infra/terraform/shared` (D9); and the
  order for an infrastructure change and a release (D11: merge and apply the
  infrastructure change, then tag). It lists no GitHub setting as still to be set:
  the environments, their variable, the `prod` reviewer and the ruleset are
  confirmed (design.md S8). No email address, secret, token or account id. Verify:
  the examples of 1.6 pass.

## 4. Verify and docs

Do not read the full-suite hook output. Redirect each command's output to a file
under `/tmp` and read the exit code and the summary line from the file.

- [ ] 4.1 `bin/tf-check` exits 0.
- [ ] 4.2 `bundle exec rspec` (the whole suite) passes.
- [ ] 4.3 `bundle exec cucumber` passes.
- [ ] 4.4 `bundle exec rubocop` is clean.
- [ ] 4.5 `bin/check-action-pins .github/workflows/*.yml` exits 0 with no output.
- [ ] 4.6 `openspec validate apply-on-merge --strict` passes. There is no
  `sam validate`: SAM was removed in `remove-sam`.
- [ ] 4.7 `git diff --stat` and `git status --short` show only
  `.github/workflows/apply.yml`, `docs/runbooks/adopt-terraform.md`, the new files
  of group 1 (including `spec/fixtures/apply/`) and this change's directory.

## Workflow follow-up

- No GitHub setting is left to set (design.md S8). When a second maintainer joins,
  turn on "prevent self-review" for `prod` and a required review rule for
  `.github/workflows/`, `bin/` and `policy/`.
- The user watches the first real Terraform merge: both jobs run, the digest check
  passes, and each job summary shows the `Applied <env>` line. A conftest or digest
  failure on the first run is the real-runner check that sealed tests cannot give.
- Archive the change on this branch, in the same pull request, before it merges
  (`openspec archive apply-on-merge`, after the checks of group 4 pass).
