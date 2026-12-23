# Tasks

Every command's output goes to a file under `/tmp` and is read from there. No
task commits, edits `.talismanrc`, runs `pinact`, or runs a command that reaches
AWS (`aws`, `sam`, `gh`, `terraform init`, `plan`, `apply` or `import` against
a backend). Group 1 edits guarded files: the user opens the test guard first,
and a write that is blocked as expired stops the work until the user opens it
again.

## 1. Red tests

Write the tests first and show each red for the right reason: an expectation
failure (a missing `iam-broad-resource` message, a missing step, a missing
runbook text), not a syntax error or a NameError. Each OpenSpec scenario below
has exactly one example, tagged with its requirement and scenario slugs.

- [x] 1.1 `policy/plan/iam_test.rego`: add `test_` rules for the scenarios of
  the ADDED requirement in `plan-policies` (broad Resources on the five
  carriers and as lists, odd `Effect`, named Resources, the accepted limits,
  allowlisted actions and `NotAction`, one message, the modules' policies, wrong
  types and unknown policies), and change the header comment. Verify:
  `conftest verify --policy policy/plan` fails only on the new rules, with the
  `deny` set lacking `iam-broad-resource: <address>`.
- [x] 1.2 `spec/support/policy_plan.rb`: add `iam-broad-resource` to `RULE_IDS`
  (ten), add a statement with Resource `arn:*` and Action `s3:GetObject` to the
  broken policy of `every_rule_broken`, and change "nine" to "ten" in its
  comment. Verify: the example `gives every policy a unit test file, names ten
  rule ids and verifies` fails because the ids differ.
- [x] 1.3 `spec/policy/plan_policy_spec.rb`: change "nine" to "ten" in the
  headings and titles; add one example per ADDED scenario of `plan-policies`
  (slugs under the requirement `a-broad-resource-is-denied-for-an-action-off-the-allowlist`),
  including the pinned modules' statements and the wrong-type and unknown cases;
  in the example `prints only the rule id and the address` add a statement
  `arn:*MARKER_BROAD` to the broken policy and its `iam-broad-resource` message
  to the expected list. Verify: with `GREETER_TERRAFORM_TESTS=1`, the new and
  changed examples fail on messages, and the others pass.
- [x] 1.4 `spec/fixtures/drift/bin/terraform`: answer `plan` with `-out=<file>`
  by creating the file, and `show -json <file>` by printing `FAKE_SHOW_OUT` on
  stdout and `FAKE_SHOW_ERR` on stderr and exiting `FAKE_SHOW_EXIT` (default 0);
  update its header comment. Verify: `bundle exec rspec spec/workflows/drift_workflow_spec.rb`
  still passes its existing examples.
- [x] 1.5 `spec/workflows/drift_workflow_spec.rb`: add a sealed runner for the
  policy step (separate `HOME`, workspace and `RUNNER_TEMP`; a decoy `conftest`
  first on `PATH`; the stub `spec/fixtures/policy_step/bin/conftest` copied to
  `$RUNNER_TEMP/conftest/conftest`), and one example per ADDED scenario of
  `drift-detection` for the plan file and the policy check (two scenarios of
  "The plan step writes the plan file and reports that it planned", nine of "The
  drift plan is checked against the policies"). Verify: the new examples fail
  because the steps, the `-out` argument and `planned=true` do not exist, and
  the existing examples pass.
- [x] 1.6 `spec/docs/policy_on_pull_request_runbook_spec.rb`: add
  `iam-broad-resource` to `rule_ids`, change "nine" to "ten" in its comments and
  title. Verify: the example `gives each of the ten rule ids one sentence on the
  fix` fails because the runbook does not name `iam-broad-resource`.
- [x] 1.7 `spec/docs/detect_drift_docs_spec.rb`: add the three examples of the
  requirement `the-runbook-explains-a-policy-failure-of-a-drift-run`. Verify:
  they fail because the subsection "When drift is reported" has no entry for a
  policy failure.
- [x] 1.8 Run the full spec files above and write the red reason of each new
  example in `/tmp/red-plan-policy-follow-ups.txt`. Verify: no example is red
  for a syntax error or a NameError.

## 2. The rule

- [x] 2.1 `policy/plan/iam.rego`: add `iam-broad-resource` and its helpers
  after `iam-wildcard-resource` as design.md D1 says, using `statement_pairs`,
  `allows`, `allowlist` and `plan.message`, with a comment that names the shapes
  (a) to (d) and points to design.md. The allowlist and the other rules do not
  change. Verify: `conftest verify --policy policy/plan` passes, all rules of
  `iam_test.rego` green.
- [x] 2.2 Run `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/policy/plan_policy_spec.rb`.
  Verify: every example passes, including the ten-id example and the marker
  example.

## 3. The workflow

- [x] 3.1 `.github/workflows/drift.yml`: add the step `Install conftest`
  (`bin/install-conftest`) directly after `setup-terraform`. Verify: the
  scenario "Conftest is installed from main before the credentials" passes.
- [x] 3.2 `.github/workflows/drift.yml`: add `-out` to the plan command and
  write `planned=true` for exit 0 and 2 before the `case`; keep the `case`
  as it is. Verify: the two scenarios of the plan file requirement pass, and the
  existing plan examples pass.
- [x] 3.3 `.github/workflows/drift.yml`: add the step `Check the drift plan
  against the policies` after the plan step, with `shell: bash`, as design.md D3
  says, copying the
  conftest call, the `jq` filter and `fence_for` from the gate step of
  `plan.yml` (not editing `plan.yml`). Verify: the eight scenarios of "The drift
  plan is checked against the policies" other than the install scenario pass.
- [x] 3.4 `.github/workflows/drift.yml`: update the header comment (what fails
  the run, where the plan goes, where the policies come from). Verify:
  `bundle exec rspec spec/workflows/drift_workflow_spec.rb` passes, and
  `git diff --stat` shows `plan.yml`, `apply.yml`, `cd.yml` and
  `infra/terraform` unchanged.

## 4. The runbook

- [x] 4.1 `docs/runbooks/adopt-terraform.md`, section "Policy on pull request":
  change "nine" to "ten" and add the bullet for `iam-broad-resource` (one
  sentence: name the service and the resource in the statement, or ask in a
  policy pull request to add an action with no resource type to the allowlist).
  Verify: `bundle exec rspec spec/docs/policy_on_pull_request_runbook_spec.rb`
  passes.
- [x] 4.2 `docs/runbooks/adopt-terraform.md`, subsection "When drift is
  reported": add the entry of design.md D5. Verify:
  `bundle exec rspec spec/docs/detect_drift_docs_spec.rb` passes.

## 5. Verify and docs

- [x] 5.1 `bundle exec rspec` (all of it, including `GREETER_TERRAFORM_TESTS=1`
  for the terraform examples). Verify: 0 failures.
- [x] 5.2 `bundle exec cucumber`. Verify: 0 failures.
- [x] 5.3 `bundle exec rubocop`. Verify: no offenses.
- [x] 5.4 `bin/tf-check`. Verify: exit 0.
- [x] 5.5 `bin/check-action-pins .github/workflows/*.yml`. Verify: exit 0 (no
  action is added).
- [x] 5.6 `openspec validate --all --strict --no-interactive`. Verify: every
  item valid, no requirement text over 500 characters.
- [x] 5.7 `git status` and `git diff --stat`. Verify: only the files of this
  change changed, and the guard line of `bin/agent-stop-check`, if any, is
  reported to the user and not undone.

Not a task for the agent: after the merge, the user runs `drift.yml` by hand
once (`gh workflow run drift.yml --ref main`) and checks that both jobs,
`Drift (stage)` and `Drift (prod)`, show `policy: pass` in their summaries and
that the protection check still passes. This is the first check of the ten rules
against the real plans. With no drift both plan steps pass, so this run does not
show that `planned=true` survives a failed plan step; the first run that finds
drift does.
