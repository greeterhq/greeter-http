## 1. Red tests

Write every test below first and show each one red for the right reason (a
missing file, `NameError`, a missing mode or an expectation failure, not a
syntax error). Do not edit an existing file under `spec/` or `features/`, or an
existing Terraform test, to make a test pass. The test guard protects them
too; task 1.9 lists the only two edits to protected files that are allowed,
and only while the user has opened the guard for the red tests.

Tags: each example carries `@requirement-<requirement slug>` and
`@scenario-<scenario slug>`. The slugs are the headings lowercased, with runs
of non-alphanumeric characters turned into one `-`. Requirement slugs used
below:

- `ra` = `the-shared-root-adopts-the-github-oidc-roles-by-import`
- `rb` = `the-plan-role-reads-like-the-drift-role-and-trusts-only-pull-requests-of-this-repository`
- `r1` = `the-workflow-plans-pull-requests-that-change-the-terraform-root`
- `r2` = `each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release`
- `r3` = `pull-request-mode-of-the-plan-gate-prints-a-report-without-values`
- `r4` = `a-stateful-destroy-fails-unless-an-admin-or-maintainer-approved-it`
- `r5` = `plan-output-goes-only-to-a-file`
- `r6` = `one-comment-per-pull-request-is-written-by-a-job-with-no-aws-access`
- `r7` = `every-action-is-pinned-and-any-error-fails-the-job`
- `r8` = `the-runbook-turns-on-plan-on-pull-request`

Every test has no network access, no AWS and no GitHub. Sealed step runs
follow `spec/workflows/drift_workflow_spec.rb`: `unsetenv_others`, a `PATH` of
the `#!/bin/sh` stubs in `spec/fixtures/plan/bin` then `/usr/bin:/bin`, a
temporary `HOME`, and only the step's own `env` with its `${{ }}` values
replaced. Steps are found by what they run, not by id.

- [x] 1.1 `spec/bin/tf_plan_check_plan_role_spec.rb`, with the fixture
  `spec/fixtures/tf_plan/plan-role.json` (the two creates of
  `module.plan_role`, no import).
  - `ra` / `the-plan-role-plan-passes-the-shared-gate`
  - `ra` / `a-malformed-plan-role-plan-fails-the-shared-gate` (only the role
    created, only the policy created, both plus the drift role's creates, both
    plus another create, an update, a delete, a replace and an import
    alongside; each exits 1, and the missing one prints `create missing`)
- [x] 1.2 `spec/bin/tf_plan_check_pull_request_spec.rb`, with fixtures
  `spec/fixtures/tf_plan/pull-request-*.json` built by the spec from one base
  plan (the existing `import-only.json` is read, not changed).
  - `r3` / `a-plan-with-no-change-prints-the-empty-digest`
  - `r3` / `changes-are-listed-with-attribute-names` (also the line forms and
    an import listed as `import`)
  - `r3` / `the-digest-covers-sorted-address-and-action-pairs`
  - `r3` / `no-plan-value-is-printed`
  - `r3` / `names-are-made-printable`
  - `r3` / `bad-input-and-bad-flags-exit-2`
  - `r4` / `deleting-or-replacing-a-stateful-type-fails` (table-driven over
    the six types, delete and replace)
  - `r4` / `other-changes-to-stateful-types-and-stateless-deletes-pass`
  - `r4` / `turning-off-protection-counts-as-a-stateful-destroy` (the table's
    `deletion_protection_enabled`, the table's `point_in_time_recovery`
    `enabled` true to false or the block removed, and the key's `is_enabled`;
    also that a log group's `retention_in_days` and the key's `policy` stay
    unguarded)
  - `r4` / `the-approval-flag-passes-a-stateful-destroy`
- [x] 1.3 `spec/workflows/plan_workflow_spec.rb`: static reads of
  `.github/workflows/plan.yml`.
  - `r1` / `triggers-paths-and-permissions`
  - `r1` / `every-file-the-root-reads-is-in-the-relevant-list` (reads the
    root's `.tf` files and the relevance check's list from `plan.yml`; also
    shows the check fails on a sample `.tf` text that reads
    `${path.module}/../../../README.md` and on one whose path is a variable
    other than `var.lambda_zip`)
  - `r2` / `jobs-are-named-and-limited`
  - `r2` / `steps-run-in-the-decided-order`
  - `r2` / `tools-come-from-the-base-commit`
  - `r5` / `no-artifact-is-uploaded`
  - `r6` / `the-comment-job-has-no-aws-access-and-runs-no-pull-request-code`
  - `r6` / `the-comment-job-runs-after-a-failed-plan-job`
  - `r7` / `every-action-is-pinned-to-a-commit-sha` (runs
    `bin/check-action-pins` and compares the SHAs with `drift.yml`)
  - `r7` / `a-step-error-fails-the-job`
  - `r7` / `values-reach-the-shell-only-through-env`
- [x] 1.4 `spec/workflows/plan_workflow_steps_spec.rb`: sealed runs of single
  steps of `plan.yml` and of the comment job, with stubs for `terraform`,
  `gh`, `bin/tf-plan-check` and `bin/package-lambda` in
  `spec/fixtures/plan/bin`.
  - `r1` / `a-pull-request-from-a-fork-plans-nothing`
  - `r1` / `a-pull-request-from-this-repository-is-planned`
  - `r1` / `only-a-change-to-a-relevant-file-is-planned` (table-driven over
    the five entries of the list, as `filename` and as `previous_filename`)
  - `r1` / `a-failed-change-lookup-counts-as-relevant`
  - `r1` / `a-missing-plan-role-arn-fails-before-credentials`
  - `r2` / `a-changed-lock-file-stops-the-plan-before-credentials`
  - `r2` / `values-from-state-are-checked-before-use`
  - `r2` / `the-plan-is-read-only-and-uses-the-deployed-code`
  - `r4` / `approval-needs-the-label-and-an-admin-or-maintainer`
  - `r4` / `the-actor-who-last-added-the-label-counts`
  - `r4` / `a-failed-lookup-is-no-approval`
  - `r4` / `the-gate-gets-the-flag-only-from-the-approval-step`
  - `r5` / `plan-output-is-written-to-files-on-the-runner`
  - `r5` / `a-failed-plan-logs-only-error-lines`
  - `r5` / `the-summary-shows-only-the-gate-report`
  - `r6` / `the-report-reaches-the-comment-job-as-one-base64-line`
  - `r6` / `a-stale-run-does-not-overwrite-a-newer-comment`
  - `r6` / `the-comment-is-found-by-its-marker-and-updated-in-place`
  - `r6` / `the-comment-has-a-section-per-environment`
  - `r6` / `the-report-cannot-break-out-of-its-fence`
  - `r6` / `nothing-is-written-when-no-plan-ran` (a marked comment with the
    head commit unchanged is updated by `PATCH` to the marker and
    `No relevant file changed at <head sha>. No plan ran.`; with a changed
    head commit no `PATCH`; with no marked comment no `POST` and no `PATCH`;
    one job planned gives the fixed section line)
- [x] 1.5 `spec/infra/plan_role_spec.rb`: static reads of the shared root.
  - `rb` / `the-plan-role-uses-the-drift-policy-file-and-no-copy`
  - `rb` / `the-plan-role-arn-is-an-output`
- [x] 1.6 `infra/terraform/shared/tests/the-plan-role-has-the-decided-settings-and-subject.tftest.hcl`
  (mock provider, `command = plan`, `-var-file=shared.tfvars`, an
  `override_resource` for each of the four import targets, as the existing
  shared tests do).
  - `rb` / `the-plan-role-has-the-decided-settings-and-subject`
- [x] 1.7 `infra/terraform/shared/tests/only-the-plan-role-trusts-a-pull-request-subject.tftest.hcl`
  (same setup).
  - `rb` / `only-the-plan-role-trusts-a-pull-request-subject`
- [x] 1.8 `spec/docs/plan_on_pull_request_runbook_spec.rb`: reads
  `docs/runbooks/adopt-terraform.md`.
  - `r8` / `the-steps-are-in-order`
  - `r8` / `each-step-has-a-check-and-a-recovery`
  - `r8` / `the-ruleset-command-lists-the-six-checks`
- [x] 1.9 Two edits to protected files, allowed only while the user has
  opened the guard for the red tests (do not open, close or work around the
  guard yourself; if it is closed, wait for the user):
  - Edit the existing example of `ra` /
    `all-three-roles-use-the-pinned-module` (most likely in
    `spec/infra/terraform_shared_root_spec.rb`; find it by its tags) so that
    it asserts the five module blocks `cd_prod_role`, `cd_stage_role`,
    `slo_report_role`, `drift_role` and `plan_role`. Change nothing else in
    that file.
  - If the file that traces the Terraform tests (the `terraform: true`
    examples) lists the `.tftest.hcl` files, add the two new files of 1.6 and
    1.7 to it, in its existing format. If it does not list them, leave it.
- [x] 1.10 Run the new tests and record, for each, that it fails and why.
  No scenario has two examples and none has none: check by listing every
  `@scenario-` tag in the new files against the scenario headings of the two
  spec deltas.

## 2. Shared root: the plan role

- [x] 2.1 `infra/terraform/shared/variables.tf`: add `plan_role_name`,
  `plan_description`, `plan_policy_name` and `plan_subjects`, each with a
  description and no default. No `plan_policy_file` variable.
- [x] 2.2 `infra/terraform/shared/main.tf`: add `module "plan_role"` from the
  pinned `github-oidc-role` source, `policy_json =
  file("${path.module}/${var.drift_policy_file}")`, with a comment that says
  why the file is reused (design.md D2). Leave `path` and
  `max_session_duration` at the module defaults. Update the header comment.
- [x] 2.3 `infra/terraform/shared/outputs.tf`: add `plan_role_arn` with the
  description in the spec. `infra/terraform/shared/shared.tfvars`: add
  `greeter-http-plan`, its description, `greeter-http-plan` as policy name and
  the one subject `repo:greeterhq@343557488/greeter-http@1411751625:pull_request`.
- [x] 2.4 `infra/terraform/shared/policies/README.md`: say the plan role
  shares `drift.json`, with its trust, and that a change to `drift.json` is a
  change to both roles. Change "the four roles" to five. Read the other
  sections against the new role before changing them.
- [x] 2.5 Run `terraform fmt`, `terraform init -backend=false`,
  `terraform validate` and `terraform test` for the shared root through
  `bin/tf-check`, and show tests 1.5 to 1.7 green. Run nothing that reaches
  AWS: no `plan`, `apply`, `import` or `state`.

## 3. The plan gate

- [x] 3.1 `bin/tf-plan-check`: move `action` from `TfPlanCheckShared` and
  `TfPlanCheckRelease` into `TfPlanCheck` (design.md D6) and point both at it.
  Change nothing else in those modules. Run the existing `--shared` and
  `--release` specs and the adoption specs unedited; they stay green.
- [x] 3.2 `bin/tf-plan-check --shared`: pick the shape as design.md D6 says
  (any import, else a `module.plan_role` create, else the drift role plan),
  add the plan role shape, and print `create missing` for a missing create of
  the plan role shape. Test 1.1 turns green. The drift and adoption shapes
  behave as before.
- [x] 3.3 `bin/tf-plan-check --pull-request [--allow-stateful-destroy]`: add
  `TfPlanCheckPullRequest`, the stateful type list as one frozen constant, the
  report, the digest and the guard. `--allow-stateful-destroy` is valid only
  with `--pull-request`; update the usage line and the header comment of the
  script. Include the S7 guard: an update that turns off an
  `aws_dynamodb_table`'s `deletion_protection_enabled` (from `true` to
  `false`), an `aws_dynamodb_table`'s point-in-time recovery (the
  `point_in_time_recovery` block's `enabled` from `true` to `false`, or the
  block removed) or an `aws_kms_key`'s `is_enabled` (from `true` to `false`)
  needs the flag, with the stderr line the spec gives. Test 1.2 turns green.
- [x] 3.4 RuboCop clean for `bin/tf-plan-check` and the new specs.

## 4. The workflow

- [x] 4.1 `.github/workflows/plan.yml`: the triggers with no `paths` filter
  (design.md D9), `permissions: {}`,
  `defaults.run.shell: bash`, concurrency and the header comment (what it
  does, what fails, where the plan goes, the auth and the required variable),
  in the style of `drift.yml`.
- [x] 4.2 The `plan-stage` job, with `permissions` exactly `contents: read`,
  `id-token: write`, `issues: read` and `pull-requests: read`: fork check, the relevance check with the
  list of design.md D10 (`gh api --paginate` of `pulls/<n>/files` with
  `GH_TOKEN` from `github.token` through `env`, `relevant=false` and a notice
  when no relevant file changed, `relevant=true` on any lookup failure, every
  later step's `if` requiring it, and the job output `planned`), plan role
  check, the two
  checkouts, setup, credentials, init of the base root, the output read with
  its checks, `bin/package-lambda`, init of `pr/`, the plan to files.
  Actions are pinned with the SHAs and version comments copied from
  `drift.yml`. Security fixes in these steps (design.md S1, S4, S8): the lock
  file check before credentials (head `.terraform.lock.hcl` equals the base's,
  fixed `::error::` otherwise); the fork check treats an empty or differing
  head repository as a fork; the `Error:` lines are cut to 300 characters and
  printed between `::stop-commands::<token>` and its end token, with a token
  made at run time.
- [x] 4.3 The approval step and the gate step of `plan-stage`, with the job
  summary and the job output `report`. The step order and wording follow the
  spec; every value reaches the shell through `env`. Security fixes (design.md
  S3, S5, S8): the report is cut to 60000 characters and written as one line of
  base64; the summary fences the report and the blocked lines with a fence
  longer than any backtick run inside; the pull request number is checked as
  digits before it goes into an API path.
- [x] 4.4 The `plan-prod` job: the same as `plan-stage` with the environment
  changed. Test 1.3's equality example guards the copy.
- [x] 4.5 The `comment` job: no `uses`, marker lookup among
  `github-actions[bot]` comments, the fence, the 60000-character cut, the
  update or create. Security fixes (design.md S3, S6, S8): decode the base64
  report, read `pulls/<n>` and write nothing when the head commit is no longer
  the one planned, and when neither plan job's `planned` is `true` either
  update the marked comment by `PATCH` to the marker and the line `No relevant
  file changed at <head sha>. No plan ran.` (after the same head commit
  check) or, with no marked comment, call no `POST`, name the planned commit in the comment, and check the
  comment id as digits before it goes into a path. Tests 1.3 and 1.4 turn
  green.
- [x] 4.6 Run `bin/check-action-pins .github/workflows/plan.yml`. Do not run
  `pinact`: CI's lint job does.

## 5. Runbook

- [x] 5.1 `docs/runbooks/adopt-terraform.md`: add the section "Plan on pull
  request" at the end, with the five steps in the spec's order, each with
  `Check:` and `If it fails:`, the exact `gh variable set`, `gh label create`
  and ruleset `gh api` commands, the six contexts and `strict` on. Say in the
  intro that the section starts after the change has merged, say that anyone
  with write access to the repository can read both environments' state
  through this role (design.md S2) so write access stays small, add to step 1 a
  Check that no `function_environment` value in `stage.tfvars` or `prod.tfvars`
  is a secret, and say that a pull request that changes none of the relevant
  files (design.md D10) still runs both plan checks, which pass with a notice
  in the job summary and create no comment (an existing plan comment is
  updated to say no plan ran), so the required checks do not block it
  (design.md D9). In step 4, the Check also confirms that each plan check's
  job summary shows the relevance check ran without its lookup-failed line.
  Test 1.8 turns green.
- [x] 5.2 Do not run the runbook's commands. They reach AWS or GitHub; the
  user runs them.

## 6. Verify and docs

- [x] 6.1 `bundle exec rspec` (the new files first, then the whole suite) and
  `bundle exec cucumber`, both green. The `terraform: true` examples need
  `GREETER_TERRAFORM_TESTS=1`.
- [x] 6.2 `bundle exec rubocop` clean.
- [x] 6.3 `bin/tf-check` passes for both roots (fmt, init without backend,
  validate, tflint, checkov, test).
- [x] 6.4 `openspec validate plan-on-pull-request --strict`, then
  `openspec validate --all --strict --no-interactive`.
- [x] 6.5 Check that `cd.yml`, `drift.yml`, `policies/drift.json` and the
  service root have no diff, and that no file holds an email address, a
  secret or a token.
- [x] 6.6 Hand over to the user, who commits and runs the runbook section.
  Do not commit, and do not touch `.talismanrc`.
