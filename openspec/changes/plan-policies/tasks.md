## 1. Red tests

Write every test below first and show each one red for the right reason (a
missing file, an undefined rule or function, a `NameError` or an expectation
failure, not a syntax error). Do not edit an existing file under `spec/` or
`features/` to make a test pass. The test guard protects `spec/` and
`features/`: the user opens it for 1.6 in their own terminal, and the agent does
not touch the guard.

Each RSpec example carries the metadata `requirement:` and `scenario:` with the
slugs below, one example per scenario. Requirement slugs:

- `p1` = `plan-policies-in-policy-plan-deny-unsafe-table-key-log-group-and-iam-settings`
- `p2` = `a-rule-denies-only-a-known-value-and-names-no-value`
- `p3` = `bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check`
- `t1` = `bin-tf-check-verifies-the-plan-policies`
- `t2` = `bin-tf-check-rejects-forbidden-rego-builtins`

No test has network access, AWS, GitHub or Docker. Examples that run a script
run it sealed: `unsetenv_others`, a `PATH` of the stub directory plus
`/usr/bin:/bin`, a temporary `HOME`, and only the variables the example names.

Where each requirement's tests live:

| Requirement | File |
|---|---|
| `p1` | `spec/policy/plan_policy_spec.rb` (1.2) and the Rego files of 1.1 |
| `p2` | `spec/policy/plan_policy_spec.rb` (1.2) and the Rego files of 1.1 |
| `p3` | `spec/bin/install_conftest_spec.rb` (1.3) |
| `t1` | `spec/bin/tf_check_policy_spec.rb` (1.4) and `spec/workflows/terraform_job_policy_spec.rb` (1.5) |
| `t2` | `spec/bin/tf_check_policy_spec.rb` (1.4) |

- [ ] 1.1 Rego unit tests, one `_test.rego` beside each policy file. Each has a
  `test_` rule for every case of the matching scenarios, with the same plan
  shapes. They fail red because the policy files and helper functions they call
  do not exist yet.
  - `policy/plan/lib/plan_test.rego`: the unknown-path helper (whole value
    unknown, a prefix unknown, a nested block attribute unknown, a known
    `null`) and the statement and list normalisation of D4.
  - `policy/plan/dynamodb_test.rego`: `dynamodb-deletion-protection`,
    `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled` (including a block
    with no `kms_key_arn`, with `""` and with an ARN, all passing).
  - `policy/plan/kms_test.rego`: `kms-key-rotation`.
  - `policy/plan/log_group_test.rego`: `log-group-retention`,
    `log-group-kms-key`.
  - `policy/plan/iam_test.rego`: `iam-wildcard-resource` (the five allowlisted
    actions, the five that are not, letter case, list and string forms, a Deny
    statement, and `Effect` `allow`, `Alow` and none counted as Allow),
    `iam-not-action-or-resource`, and the three IAM carriers
    (`aws_iam_role_policy`, `aws_iam_policy`, `inline_policy`).
  - Security review S7 and S9, in `policy/plan/lib/plan_test.rego` and each rule's
    test file: `printable` replaces each character outside printable ASCII by
    `?` (newline, escape, a non-ASCII letter); and a known value of the wrong
    type (a `policy` that is a number or invalid JSON, a `Statement` that is a
    string, an `Action` that is a number, a block that is a string) raises no
    error and gives no denial.
- [ ] 1.2 `spec/policy/plan_policy_spec.rb`, tagged `terraform: true`, with the
  new support file `spec/support/policy_plan.rb` (a builder for plan JSON with
  `resource_changes`, `change.after` and `change.after_unknown`, written to a
  temporary directory, and a runner for `conftest test --policy policy/plan
  --output json` that returns the exit code and the sorted failure messages).
  - `p1` / `every-policy-has-a-unit-test-file`
  - `p1` / `a-table-with-all-three-protections-passes`
  - `p1` / `a-table-that-lacks-a-protection-is-denied`
  - `p1` / `a-key-without-rotation-is-denied`
  - `p1` / `a-log-group-needs-a-positive-retention-and-a-key`
  - `p1` / `resource-star-is-allowed-only-for-allowlisted-actions`
  - `p1` / `the-allowlist-holds-exactly-five-actions`
  - `p1` / `notaction-and-notresource-in-an-allow-are-denied`
  - `p1` / `trust-policies-and-other-policies-are-not-checked`
  - `p1` / `a-deleted-resource-is-not-checked-and-every-other-action-is`
  - `p2` / `an-unknown-value-passes`
  - `p2` / `a-known-bad-value-is-denied-next-to-an-unknown-one`
  - `p2` / `a-message-holds-the-rule-id-and-the-address-only` (the marker strings
    are in tags, a `Sid` and an ARN; the output of the whole `conftest test`
    call is searched; one address holds a raw newline, an escape character and
    a non-ASCII letter)
- [ ] 1.3 `spec/bin/install_conftest_spec.rb`, with the stubs
  `spec/fixtures/policy/bin/uname` (prints the system and machine a variable
  names) and `spec/fixtures/policy/bin/curl` (writes the fixture archive the
  example builds with `tar`, or exits 22, and logs that it was called), and the
  real `tar`. The matching-archive example runs a copy of the script with the
  pinned hash replaced by the fixture's.
  - `p3` / `the-script-pins-the-version-and-the-hash` (also asserts
    `--proto-redir '=https'`, `--max-time` and `--max-filesize`)
  - `p3` / `a-matching-archive-is-unpacked-and-put-on-path` (also: a stale
    `conftest` and a symlink already in `$RUNNER_TEMP/conftest`, and archive
    members `other` and `curl`; the directory ends with one regular file)
  - `p3` / `a-mismatch-fails-before-anything-is-unpacked`
  - `p3` / `a-failed-download-fails-with-a-fixed-message`
  - `p3` / `on-macos-it-only-checks-that-conftest-is-on-path`
  - `p3` / `an-unsupported-system-or-a-missing-runner-variable-fails`
- [ ] 1.4 `spec/bin/tf_check_policy_spec.rb`. The scan examples copy
  `bin/tf-check` into a temporary tree with its own `policy/` and
  `infra/terraform/` directories (the script resolves paths from `__dir__`), so
  the script has no new switch. Fake `conftest`, `terraform`, `tflint` and
  `checkov` log each call, as `spec/bin/tf_check_spec.rb` does.
  - `t1` / `the-verify-runs-first-with-the-aws-variables-removed`
  - `t1` / `a-missing-conftest-fails-with-a-fixed-message`
  - `t1` / `a-failed-verify-stops-the-checks`
  - `t2` / `each-forbidden-builtin-fails-the-check`
  - `t2` / `whitespace-does-not-hide-a-builtin`
  - `t2` / `other-text-passes`
- [ ] 1.5 `spec/workflows/terraform_job_policy_spec.rb` (reads `ci.yml`).
  - `t1` / `the-ci-job-installs-conftest-before-it-runs-the-checks`
- [ ] 1.6 The existing example that the new first check makes stale (design.md
  D8). The user opens the guard and says go; the agent then edits only this file:
  `spec/bin/tf_check_spec.rb` gets a fake `conftest` in its fake directory,
  logging and failing on request as the other fakes do. Its examples
  `all-checks-pass` and `the-checks-run-in-order-and-stop-at-the-first-failure`
  keep their expectations. If the new first call breaks the order assertion, stop
  and say so before changing it.
- [ ] 1.7 Run the new and the changed spec files and `conftest verify --policy
  policy/plan`, and show each example red for the right reason. Run
  `bundle exec rubocop` on the new Ruby files.

## 2. Implementation

The agent writes only the files named here. It does not edit `plan.yml`,
`cd.yml`, `drift.yml`, `cost.yml`, `bin/tf-plan-check`, the runbook, the shared
root, the greeter-http root or anything under `lib/`, and it does not run `gh`,
`aws`, `terraform`, `sam` or `pinact`, and does not edit `.talismanrc`. It
downloads nothing; conftest is the Homebrew one.

- [ ] 2.1 Write `policy/plan/lib/plan.rego` and the policy files
  `dynamodb.rego`, `kms.rego`, `log_group.rego` and `iam.rego` as in design.md D1
  to D4, with the allowlist of design.md in `iam.rego`. Rego v1 syntax, and no
  `http.send`, `opa.runtime`, `net.lookup_ip_addr` or `trace`, not even in a
  comment. A statement counts as an Allow unless its `Effect` is exactly `Deny`
  (S3). Every message is built with `printable(address)` (S7). Make 1.1 and 1.2
  pass.
- [ ] 2.2 Write `bin/install-conftest` as in design.md D5, executable, RuboCop
  clean. The pinned hash and version appear once each. It removes and recreates
  `$RUNNER_TEMP/conftest`, passes `--proto-redir '=https'`, `--max-time 120` and
  `--max-filesize 104857600` to `curl`, and unpacks only the member `conftest`
  (S4). Make 1.3 pass.
- [ ] 2.3 Change `bin/tf-check` as in design.md D6: the scan, then `conftest
  verify`, both before the Terraform checks, with the fixed messages of the
  scenarios. Keep it one standalone file and RuboCop clean (split helpers
  rather than disabling a cop). Make 1.4 pass, and the examples of 1.6 stay
  green.
- [ ] 2.4 Add the step `Install conftest` (`run: bin/install-conftest`, no
  `uses`, no `env`) to the `terraform` job of `.github/workflows/ci.yml`, before
  "Terraform checks". Update the comment above the job. Make 1.5 pass.
- [ ] 2.5 Run the files of 1.1 to 1.6 and show each green. Run `conftest verify
  --policy policy/plan` and show it green.

## 3. Verify and docs

- [ ] 3.1 `bundle exec rspec` (the whole suite) and `bundle exec cucumber` pass.
  Do not read the full-suite hook output; read the exit code and the summary
  line. `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` passes with
  the Homebrew conftest on `PATH`.
- [ ] 3.2 `bundle exec rubocop` is clean.
- [ ] 3.3 `bin/check-action-pins .github/workflows/*.yml` exits 0.
- [ ] 3.4 `git diff --stat main` shows only `policy/plan/`, `bin/install-conftest`,
  `bin/tf-check`, `.github/workflows/ci.yml`, `spec/bin/tf_check_spec.rb`, the
  files of group 1 and this change's directory.
- [ ] 3.5 `openspec validate plan-policies --strict` passes. There is no `sam
  validate`: SAM was removed in `remove-sam`, and the agent does not run `sam`.
  The agent does not run the whole `bin/tf-check` either, because its `terraform
  init` downloads providers; the user runs it (3.6).
- [ ] 3.6 User, on this pull request: run `bin/tf-check` locally; read the
  `Install conftest` step in the `Terraform` job (a pass checks the SHA-256 of
  design.md D5; if talisman flags the hash, decide what to allow); plan each
  environment with the commands of the runbook "Plan on pull request" (the agent
  does not run them), save each plan's JSON under `tmp/`, run `conftest test
  --policy policy/plan --output json` on each, and remove the files. The result
  is the check of the plan JSON shapes of design.md D2 and of the table of
  design.md. Report it before `policy-on-pull-request` starts.
- [ ] 3.7 Archive the change with `openspec archive plan-policies` once it has
  merged. `policy-on-pull-request` starts after that.

## 4. Decisions from the security review

No code is written for these until the user answers. Each answer that adds a
rule or changes a requirement needs a new scenario and a test first, and for 4.1
a new change. The agent does not choose.

- [ ] 4.1 S1 (unknown values hide a bad value): decide whether to open a
  follow-up change that runs `conftest test --policy policy/plan` on the plan
  of `drift.yml` (and optionally `cd.yml`), so a bad applied value is reported
  when its values are known. It changes `drift.yml`, which this change does not
  touch, and needs the plan JSON to be kept on the runner as
  `plan-on-pull-request` keeps it.
- [ ] 4.2 S2 (coverage gaps): decide whether to add rules for
  `aws_iam_user_policy`, `aws_iam_group_policy`, the three policy attachment
  resources with `AdministratorAccess` or another listed managed policy, and
  Resource values that are broad but not exactly `"*"` (for example
  `arn:aws:s3:::*`). Each is a new rule id in design.md D3, a scenario in
  `specs/plan-policies/spec.md`, a `_test.rego` case and an RSpec example.
- [ ] 4.3 S6 (`print`): decide whether `print` joins the forbidden builtins of
  `bin/tf-check`. It changes the requirement "bin/tf-check rejects forbidden Rego
  builtins" and its first scenario.
