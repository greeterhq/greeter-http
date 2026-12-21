## 1. Red tests

`plan-policies` is merged and archived, so `main` already holds `policy/plan/`
and `bin/install-conftest`. Nothing here writes or changes them.

Write every test below first and show each one red for the right reason (a
missing step, a missing file or an expectation failure, not a syntax error). Do
not edit an existing file under `spec/` or `features/` to make a test pass. The
test guard protects `spec/` and `features/`: the user opens it for 1.4 in their
own terminal, and the agent does not touch the guard.

Each RSpec example carries the metadata `requirement:` and `scenario:` with the
slugs below, one example per scenario. **Every `requirement:` and `scenario:`
tag in a test must be a string literal**: not a constant, a variable, a method
call or an interpolated string, so the trace tooling can read it as text. The
labels `o1` to `o5` in this file are shorthand for this document only; in the
test, write the full requirement slug as a literal. Requirement slugs:

- `o1` = `each-plan-job-checks-the-plan-against-the-base-policies-before-the-gate`
- `o2` = `plan-output-goes-only-to-a-file`
- `o3` = `each-environment-is-planned-at-the-pull-request-head-with-the-deployed-release`
- `o4` = `a-change-to-policy-alone-does-not-plan`
- `o5` = `the-runbook-explains-a-policy-denial`

No test has network access, AWS, GitHub or Docker. Steps that run a script body
run sealed as `spec/support/plan_step_runner.rb` does: `unsetenv_others`, a
`PATH` of `/usr/bin:/bin` plus the stub directory, a temporary `HOME` and
workspace, a temporary `GITHUB_OUTPUT`, and only the step's own `env`. Steps are
found by name, never by position alone. The new support file reads
`spec/support/plan_workflow.rb` and `plan_step_runner.rb` and does not edit them.

Where each requirement's tests live:

| Requirement | File |
|---|---|
| `o1` | `spec/workflows/plan_policy_step_spec.rb` (1.1) |
| `o2` | `spec/workflows/plan_workflow_steps_spec.rb` (1.4), the one changed scenario; the other three are unchanged |
| `o3` | `spec/workflows/plan_workflow_spec.rb` (1.4), the one changed scenario; the others are unchanged |
| `o4` | `spec/workflows/plan_relevance_policy_spec.rb` (1.2) |
| `o5` | `spec/docs/policy_on_pull_request_runbook_spec.rb` (1.3) |

- [x] 1.1 `spec/workflows/plan_policy_step_spec.rb`, with the new support file
  `spec/support/policy_step_runner.rb` (runs the install, policy or gate step of
  a named plan job sealed, once for stage and once for prod, and puts the stub
  at `$RUNNER_TEMP/conftest/conftest`) and the stub
  `spec/fixtures/policy_step/bin/conftest` (a new directory: the existing
  `spec/fixtures/policy/bin` belongs to the `bin/install-conftest` tests). The
  stub logs its arguments and its environment to a file, lists the directory
  `HOME` names, and prints the stdout, stderr and exit code that variables name.
  The decoy `conftest` of the environment scenario is made in a temporary
  directory by the support file.
  - `o1` / `the-install-step-runs-the-script-of-the-base-checkout`
  - `o1` / `the-policy-step-runs-after-the-plan-and-before-the-approval-lookup`
  - `o1` / `the-policies-come-from-the-base-checkout-only`
  - `o1` / `conftest-runs-with-only-path-home-and-xdg-data-home-set`
  - `o1` / `conftest-output-goes-only-to-files`
  - `o1` / `a-denial-is-written-as-policy-lines`
  - `o1` / `a-conftest-error-is-written-as-policy-error`
  - `o1` / `a-clean-plan-is-written-as-policy-pass`
  - `o1` / `the-gate-fails-when-the-policy-did-not-pass`
  - `o1` / `a-missing-or-unreadable-policy-result-fails-the-gate`
  - `o1` / `the-plan-gate-still-runs-and-still-decides`
- [x] 1.2 `spec/workflows/plan_relevance_policy_spec.rb` (runs the relevance
  step of each plan job sealed with a stub `gh`).
  - `o4` / `the-relevant-list-does-not-hold-policy`
  - `o4` / `a-pull-request-that-changes-only-policy-plans-nothing`
- [x] 1.3 `spec/docs/policy_on_pull_request_runbook_spec.rb`. It reads
  `docs/runbooks/adopt-terraform.md` as text, as
  `spec/docs/plan_on_pull_request_runbook_spec.rb` does, with its own copies of
  the small helpers.
  - `o5` / `the-section-says-how-to-read-a-denial`
  - `o5` / `every-rule-has-a-fix` (all nine rule ids)
  - `o5` / `the-section-says-the-policies-come-from-main`
  - `o5` / `the-section-holds-no-email-address-secret-or-token`
- [x] 1.4 The existing examples that the modified scenarios make stale (design.md
  D8). The user opens the guard and says go; the agent then edits only these
  examples and only as the modified scenario says.
  - `spec/workflows/plan_workflow_spec.rb`: `o3` /
    `steps-run-in-the-decided-order` gains the install step and the policy step
    in the order of the scenario.
  - `spec/workflows/plan_workflow_steps_spec.rb`: `o2` /
    `the-summary-shows-only-the-gate-report` runs with `tmp/policy-<env>.txt`
    holding `policy: pass`, and expects the `policy: pass` line after the report
    and no `policy:` line in the log. Two more examples of that file run the
    gate step and get the same one input, `tmp/policy-stage.txt` holding
    `policy: pass` and a newline, and nothing else:
    `the-report-reaches-the-comment-job-as-one-base64-line`, whose expected
    decoded report becomes the old report, a newline and `policy: pass` (the
    scenario "The gate fails when the policy did not pass"), and
    `the-gate-gets-the-flag-only-from-the-approval-step`. Both pass today and
    would go red once the gate reads the file.
- [x] 1.5 Run the new and the changed spec files and show each example red for
  the right reason. Run `bundle exec rubocop` on the new Ruby files.

## 2. Implementation

The agent writes only the files named here. It does not edit `policy/`, anything
under `bin/`, `ci.yml`, `cd.yml`, `drift.yml`, `cost.yml`, the shared root, the
greeter-http root or anything under `lib/`, and it does not run `gh`, `aws`,
`terraform`, `sam` or `pinact`, does not edit `.talismanrc`, and does not
commit.

- [ ] 2.1 Change both plan jobs of `.github/workflows/plan.yml` identically
  except for the environment name, as in design.md D2 and D3: the step `Install
  conftest` after `hashicorp/setup-terraform`; the step `Check the plan against
  the policies` after the plan; and the gate changes of D3 (read and classify
  `tmp/policy-<env>.txt`, append its lines to the report, the policy failure
  message). Leave `RELEVANT_PATHS`, the call of `bin/tf-plan-check` and the
  gate's `env` as they are. No `${{` in a `run` body, no new `uses:`, no
  `continue-on-error`. Update the header comment's list of what fails a plan
  job. Make 1.1, 1.2 and 1.4 pass.
- [ ] 2.2 Add the section "Policy on pull request" to
  `docs/runbooks/adopt-terraform.md`, after "Cost on pull request". It says how
  to read a denial (the job summary of the plan check and the `policy:` line of
  the plan comment, form `policy: <rule-id>: <address>`, no value, so read the
  value in the configuration or in a plan the user runs); one sentence per rule
  id on the fix, for all nine:
  - `dynamodb-deletion-protection`: set `table_deletion_protection` to `true` in
    the tfvars file;
  - `log-group-retention`: set `log_retention_days` to a positive number;
  - `iam-wildcard-resource`: name the resource, or when the action lists no
    resource type add it to the allowlist in `policy/plan/iam.rego` in a policy
    pull request, with the reason;
  - `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled`,
    `kms-key-rotation`, `log-group-kms-key`, `iam-not-action-or-resource` and
    `iam-admin-managed-policy`: the agent reads the module inputs and the rule
    in `../greeter-infra-modules` at `v0.1.0` and in `policy/plan/` and writes
    the fix from them. If a module has no input for it, the sentence says so
    and does not guess one.

  It also says that the policies come from the base commit, that a pull
  request's own change to `policy/` is not used for its plan, that a pull
  request that changes only `policy/` runs no plan, and that `conftest verify`
  in the `Terraform` job tests it. No email address, secret, token or account
  id. Make 1.3 pass.
- [ ] 2.3 Run the files of 1.1 to 1.4 and show each green. Run
  `bin/check-action-pins .github/workflows/plan.yml` and expect exit 0 with no
  output.

## 3. Verify and docs

- [ ] 3.1 `bundle exec rspec` (the whole suite) and `bundle exec cucumber` pass.
  Do not read the full-suite hook output; read the exit code and the summary
  line.
- [ ] 3.2 `bundle exec rubocop` is clean.
- [ ] 3.3 `bin/check-action-pins .github/workflows/*.yml` exits 0.
- [ ] 3.4 `git diff --stat main` shows only `.github/workflows/plan.yml`,
  `docs/runbooks/adopt-terraform.md`, the two existing spec files of 1.4, the
  files of group 1 (including `spec/fixtures/policy_step/`) and this change's
  directory.
- [ ] 3.5 `openspec validate policy-on-pull-request --strict` passes. There is no
  `sam validate`: SAM was removed in `remove-sam`, and the agent does not run
  `sam`.
- [ ] 3.6 **User task, on this change's own pull request, before the merge.** The
  pull request changes `.github/workflows/plan.yml`, a relevant path, so both
  plan jobs plan the real stage and prod configuration, with the policies of
  `main`. Check that both checks, "Terraform plan (stage)" and "Terraform plan
  (prod)", pass, and that in each job summary and in the plan comment the report
  ends with `policy: pass`. This is the real plan JSON shape check: the tests
  use plans built by hand, and only a real `terraform show -json` proves the nine
  rules read the real plans. If a report ends with `policy: error`, conftest did
  not run or its output was not usable (design.md D4, Open questions 1); stop
  and tell the agent, since the runner files are gone after the job. If it shows
  `policy: <rule-id>: <address>`, the denial is real: do not merge, and fix the
  configuration or the rule in its own change.
- [ ] 3.7 Archive the change with `openspec archive policy-on-pull-request` once
  it has merged.
