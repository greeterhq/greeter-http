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
- `p2` = `aws-managed-admin-policies-are-not-attached-to-a-role-user-or-group`
- `p3` = `a-rule-denies-only-a-known-value-and-names-no-value`
- `p4` = `bin-install-conftest-installs-conftest-0-71-1-after-a-checksum-check`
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
| `p3` | `spec/policy/plan_policy_spec.rb` (1.2) and the Rego files of 1.1 |
| `p4` | `spec/bin/install_conftest_spec.rb` (1.3) |
| `t1` | `spec/bin/tf_check_policy_spec.rb` (1.4) and `spec/workflows/terraform_job_policy_spec.rb` (1.5) |
| `t2` | `spec/bin/tf_check_policy_spec.rb` (1.4) |

- [x] 1.1 Rego unit tests, one `_test.rego` beside each policy file. Each has a
  `test_` rule for every case of the matching scenarios, with the same plan
  shapes. They fail red because the policy files and helper functions they call
  do not exist yet.
  - `policy/plan/lib/plan_test.rego`: the unknown-path helper (whole value
    unknown, a prefix unknown, a nested block attribute unknown, a known
    `null`), the statement and list normalisation of design D4, and `printable`
    (newline, escape and a non-ASCII letter each become `?`).
  - `policy/plan/dynamodb_test.rego`: `dynamodb-deletion-protection`,
    `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled` (including a block
    with no `kms_key_arn`, with `""` and with an ARN, all passing).
  - `policy/plan/kms_test.rego`: `kms-key-rotation`.
  - `policy/plan/log_group_test.rego`: `log-group-retention`,
    `log-group-kms-key`.
  - `policy/plan/iam_test.rego`: `iam-wildcard-resource` (the five allowlisted
    actions, the five that are not, letter case, list and string forms, a Deny
    statement, and `Effect` `allow`, `Alow` and none counted as Allow),
    `iam-not-action-or-resource`, both over the five carriers
    (`aws_iam_role_policy`, `aws_iam_policy`, `aws_iam_user_policy`,
    `aws_iam_group_policy`, `inline_policy`); and `iam-admin-managed-policy` (the
    four attachment types with each of the three ARNs denied; `ReadOnlyAccess`,
    `AdministratorAccess-Amplify`, a customer-managed
    `arn:aws:iam::111111111111:policy/AdministratorAccess`, the two ARNs the root
    uses and a `null` passing; an unknown `policy_arn` passing).
  - Every rule's test file also holds the malformed-value cases of S9: a value of
    the wrong type (a `policy` that is a number or invalid JSON, a `Statement`
    that is a string, an `Action` that is a number, a block that is a string, a
    `policy_arn` that is a number) raises no error and gives no denial.
- [x] 1.2 `spec/policy/plan_policy_spec.rb`, tagged `terraform: true`, with the
  new support file `spec/support/policy_plan.rb` (a builder for plan JSON with
  `resource_changes`, `change.after` and `change.after_unknown`, written to a
  temporary directory, and a runner for `conftest test --policy policy/plan
  --output json` that returns the exit code and the sorted failure messages).
  - `p1` / `every-policy-has-a-unit-test-file` (the nine ids)
  - `p1` / `a-table-with-all-three-protections-passes`
  - `p1` / `a-table-that-lacks-a-protection-is-denied`
  - `p1` / `a-key-without-rotation-is-denied`
  - `p1` / `a-log-group-needs-a-positive-retention-and-a-key`
  - `p1` / `resource-star-is-allowed-only-for-allowlisted-actions` (five
    carriers, three odd `Effect` values)
  - `p1` / `the-allowlist-holds-exactly-five-actions`
  - `p1` / `notaction-and-notresource-in-an-allow-are-denied` (five carriers)
  - `p1` / `trust-policies-and-other-policies-are-not-checked`
  - `p1` / `a-deleted-resource-is-not-checked-and-every-other-action-is`
  - `p2` / `each-admin-managed-policy-is-denied-on-each-attachment-type`
  - `p2` / `any-other-managed-policy-passes`
  - `p2` / `an-unknown-policy-arn-passes-and-a-delete-is-not-checked`
  - `p3` / `an-unknown-value-passes` (also an unknown `policy_arn`)
  - `p3` / `a-known-bad-value-is-denied-next-to-an-unknown-one`
  - `p3` / `a-message-holds-the-rule-id-and-the-address-only` (the marker strings
    are in tags, a `Sid` and an ARN; the output of the whole `conftest test`
    call is searched; one address holds a raw newline, an escape character and a
    non-ASCII letter)
- [x] 1.3 `spec/bin/install_conftest_spec.rb`, with the stubs
  `spec/fixtures/policy/bin/uname` (prints the system and machine a variable
  names) and `spec/fixtures/policy/bin/curl` (writes the fixture archive the
  example builds with `tar`, or exits 22, and logs that it was called), and the
  real `tar`. The matching-archive example runs a copy of the script with the
  pinned hash replaced by the fixture's.
  - `p4` / `the-script-pins-the-version-and-the-hash` (also asserts
    `--proto-redir '=https'`, `--max-time` and `--max-filesize`)
  - `p4` / `a-matching-archive-is-unpacked-and-put-on-path` (also: a stale
    `conftest` and a symlink already in `$RUNNER_TEMP/conftest`, and archive
    members `other` and `curl`; the directory ends with one regular file)
  - `p4` / `a-mismatch-fails-before-anything-is-unpacked`
  - `p4` / `a-failed-download-fails-with-a-fixed-message`
  - `p4` / `on-macos-it-only-checks-that-conftest-is-on-path`
  - `p4` / `an-unsupported-system-or-a-missing-runner-variable-fails`
- [x] 1.4 `spec/bin/tf_check_policy_spec.rb`. The scan examples copy
  `bin/tf-check` into a temporary tree with its own `policy/` and
  `infra/terraform/` directories (the script resolves paths from `__dir__`), so
  the script has no new switch. Fake `conftest`, `terraform`, `tflint` and
  `checkov` log each call, as `spec/bin/tf_check_spec.rb` does.
  - `t1` / `the-verify-runs-first-with-the-aws-variables-removed`
  - `t1` / `a-missing-conftest-fails-with-a-fixed-message`
  - `t1` / `a-failed-verify-stops-the-checks`
  - `t2` / `each-forbidden-builtin-fails-the-check` (five builtins, with `print`
    and `trace` as calls)
  - `t2` / `whitespace-does-not-hide-a-builtin` (also `print (`)
  - `t2` / `other-text-passes` (also `sprintf`, `printable`, `my_print` and
    `data.lib.print`)
- [x] 1.5 `spec/workflows/terraform_job_policy_spec.rb` (reads `ci.yml`).
  - `t1` / `the-ci-job-installs-conftest-before-it-runs-the-checks-and-the-tagged-specs`
    (the step before both the `bin/tf-check` step and the `rspec --tag terraform`
    step)
- [x] 1.6 The existing example that the new first check makes stale (design.md
  D8). The user opens the guard and says go; the agent then edits only this file:
  `spec/bin/tf_check_spec.rb` gets a fake `conftest` in its fake directory,
  failing on request as the other fakes do (it is the file
  `spec/fixtures/tf_check/bin/conftest`; the spec file itself is unchanged). It
  logs to `FAKE_CONFTEST_LOG`, not to `FAKE_TOOL_LOG`, because a conftest line in
  that log would change the expectations of both examples. Its examples
  `all-checks-pass` and `the-checks-run-in-order-and-stop-at-the-first-failure`
  keep their expectations. If the new first call breaks the order assertion, stop
  and say so before changing it.
- [x] 1.7 Run the new and the changed spec files and `conftest verify --policy
  policy/plan`, and show each example red for the right reason. Run
  `bundle exec rubocop` on the new Ruby files.

## 2. Implementation

The agent writes only the files named here. It does not edit `plan.yml`,
`cd.yml`, `drift.yml`, `cost.yml`, `bin/tf-plan-check`, the runbook, the shared
root, the greeter-http root or anything under `lib/`, and it does not run `gh`,
`aws`, `terraform`, `sam` or `pinact`, and does not edit `.talismanrc`. It
downloads nothing; conftest is the Homebrew one.

Do not change any `*_test.rego` file in this group. They are written in group 1;
if one looks wrong, stop and say so.

- [ ] 2.1 Write `policy/plan/lib/plan.rego` and the policy files
  `dynamodb.rego`, `kms.rego`, `log_group.rego` and `iam.rego` as in design.md D1
  to D4, with the allowlist and the three denied managed policy ARNs of
  design.md in `iam.rego`. Rego v1 syntax, and none of `http.send`,
  `opa.runtime`, `net.lookup_ip_addr`, `trace` or `print` (not even in a
  comment). A statement counts as an Allow unless its `Effect` is exactly `Deny`.
  Every message is built with `printable(address)`. The wildcard and `Not*` rules
  read the five carriers; `iam-admin-managed-policy` reads the four attachment
  types. Make 1.1 and 1.2 pass.
- [ ] 2.2 Write `bin/install-conftest` as in design.md D5, executable, RuboCop
  clean. The pinned hash and version appear once each. It removes and recreates
  `$RUNNER_TEMP/conftest`, passes `--proto-redir '=https'`, `--max-time 120` and
  `--max-filesize 104857600` to `curl`, and unpacks only the member `conftest`.
  Make 1.3 pass.
- [ ] 2.3 Change `bin/tf-check` as in design.md D6: the scan (five patterns,
  including `print`), then `conftest verify`, both before the Terraform checks,
  with the fixed messages of the scenarios. Keep it one standalone file and
  RuboCop clean (split helpers rather than disabling a cop). Make 1.4 pass, and
  the examples of 1.6 stay green.
- [ ] 2.4 Add the step `Install conftest` (`run: bin/install-conftest`, no
  `uses`, no `env`) to the `terraform` job of `.github/workflows/ci.yml`, before
  both "Terraform checks" (`bin/tf-check`) and "RSpec (Terraform test traces)"
  (`rspec --tag terraform`). Update the comment above the job. Make 1.5 pass.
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
  files of group 1 and this change's directory; after 3.7 it also shows
  `openspec/specs/` and `openspec/changes/archive/`.
- [ ] 3.5 `openspec validate plan-policies --strict` passes. There is no `sam
  validate`: SAM was removed in `remove-sam`, and the agent does not run `sam`.
  The agent does not run the whole `bin/tf-check` either, because its `terraform
  init` downloads providers; the user runs it (3.6).
- [ ] 3.6 User, on this pull request: run `bin/tf-check` locally; if talisman
  flags the hash, decide what to allow; plan each environment with the commands
  of the runbook "Plan on pull request" (the agent does not run them), save each
  plan's JSON under `tmp/`, run `conftest test --policy policy/plan --output
  json` on each, and remove the files. The result is the check of the plan JSON
  shapes of design.md D2 and of the table of design.md. Report it before
  `policy-on-pull-request` starts.
- [ ] 3.7 Owner: after 3.1 to 3.6 pass, on the branch and before the pull request,
  run `openspec archive plan-policies --yes`, which moves the change to
  `openspec/changes/archive/` and merges its deltas into `openspec/specs/`. The
  agent does not run it. `policy-on-pull-request` starts after this pull request
  merges.

## 4. Decided

Answers of the owner to the security review (design.md, "Security considerations").
No checkboxes: nothing here waits.

- S1 (unknown values): no change in this change. Running conftest on the
  `drift.yml` plan is a later follow-up.
- S2 (coverage): `aws_iam_user_policy` and `aws_iam_group_policy` join the
  carriers of `iam-wildcard-resource` and `iam-not-action-or-resource`. The new
  rule `iam-admin-managed-policy` is its own requirement (1.1, 1.2, 2.1). Broad
  ARNs such as `arn:aws:s3:::*` stay unjudged, a later follow-up.
- S6 (`print`): `print` joins the forbidden builtins, matched as
  `(?<![\w.])print\s*\(` (1.4, 2.3).
- S7 (addresses): accepted as written.
- `policy-on-pull-request`: its runbook scenario "Every rule has a fix" must list
  the nine ids when that change starts; this change does not edit it.
