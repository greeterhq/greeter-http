## Context

`plan.yml` plans stage and prod on each pull request and keeps the plan JSON on
the runner. Nothing judges the planned configuration. This change adds Rego
policies for conftest and the tools that install and test them. The next change,
`policy-on-pull-request`, runs them on each plan.

The root has four module calls and no resource of its own, so every checked
resource lives in a module at the pinned ref
`2ea83eaebbbd528d61875803761bb2b8db5983e8`, the commit of tag `v0.1.0` (I
confirmed this with `git rev-parse 'v0.1.0^{commit}'`).

## Goals / Non-goals

Goals: eight rules that judge the table, key, log groups and identity policies of
this root, a message that names the rule and the resource and no value, and a
tested way to install conftest 0.71.1 on a runner.

Non-goals: see proposal.md.

## What the rules find in this root today

I read every `.tf` file of `infra/terraform/greeter-http`, both tfvars files, and
`main.tf` of the four modules at the pinned ref
(`git -C ~/code/greeterhq/greeter-infra-modules show <ref>:modules/<name>/main.tf`).
Module files are named below as `modules/<name>/main.tf:<line>` at that ref. The
root's own files hold no resource, only module calls, so `inline_policy` and
`aws_iam_policy` do not occur.

Each row is one resource and one rule. "pass" means the module source sets a
value the rule accepts. The result is from the source and the tfvars, not from a
plan, because I run nothing that reaches AWS.

| Resource address | Rule | Result | Module file and line |
|---|---|---|---|
| `module.counter.aws_dynamodb_table.this` | `dynamodb-deletion-protection` | pass | `modules/dynamodb-counter/main.tf:10` (`var.deletion_protection_enabled`); the root passes `var.table_deletion_protection` (`main.tf:43`), `true` in `stage.tfvars:15` and `prod.tfvars:15` |
| `module.counter.aws_dynamodb_table.this` | `dynamodb-point-in-time-recovery` | pass | `modules/dynamodb-counter/main.tf:28-30` |
| `module.counter.aws_dynamodb_table.this` | `dynamodb-sse-enabled` | pass | `modules/dynamodb-counter/main.tf:32-34` (`enabled = true`; the rule does not ask for a `kms_key_arn`, D1) |
| `module.kms_key.aws_kms_key.this` | `kms-key-rotation` | pass | `modules/kms-key/main.tf:6` |
| `module.api.aws_cloudwatch_log_group.function` | `log-group-retention` | pass | `modules/lambda-http-api/main.tf:87`; the root passes `var.log_retention_days` (`main.tf:75`), 14 in `stage.tfvars:45` and `prod.tfvars:45` |
| `module.api.aws_cloudwatch_log_group.function` | `log-group-kms-key` | pass | `modules/lambda-http-api/main.tf:88` (`var.kms_key_arn`, the root's `module.kms_key.key_arn`, `main.tf:71`) |
| `module.api.aws_cloudwatch_log_group.access` | `log-group-retention` | pass | `modules/lambda-http-api/main.tf:131` |
| `module.api.aws_cloudwatch_log_group.access` | `log-group-kms-key` | pass | `modules/lambda-http-api/main.tf:132` |
| `module.api.aws_iam_role_policy.data` | `iam-wildcard-resource` | pass | `modules/lambda-http-api/main.tf:38-57`: resources are `var.table_arn` (48) and `var.kms_key_arn` (53), no `"*"` |
| `module.api.aws_iam_role_policy.data` | `iam-not-action-or-resource` | pass | same lines, no `NotAction` or `NotResource` |
| `module.api.aws_iam_role_policy.tracing` | `iam-wildcard-resource` | pass, only with the allowlist | `modules/lambda-http-api/main.tf:59-75`: `"*"` on line 71 for the three X-Ray actions on line 70 |
| `module.api.aws_iam_role_policy.tracing` | `iam-not-action-or-resource` | pass | same lines |
| `module.observability.aws_iam_role_policy.canary` | `iam-wildcard-resource` | pass, only with the allowlist | `modules/observability/main.tf:447-476`: `"*"` on line 462 for the two actions on line 461; the other statements name the bucket, the `cwsyn-*` log group pattern (line 467) and the key (line 472) |
| `module.observability.aws_iam_role_policy.canary` | `iam-not-action-or-resource` | pass | same lines |

No resource fails a rule today. Resources of the checked types that are not
checked, and why:

- `module.api.aws_iam_role.this` (`modules/lambda-http-api/main.tf:22-36`) and
  `module.observability.aws_iam_role.canary` (`modules/observability/main.tf:431-444`):
  only a trust policy (`assume_role_policy`), and neither sets `inline_policy`.
- The key policy of `module.kms_key.aws_kms_key.this`
  (`modules/kms-key/main.tf:9-48`) has `Resource = "*"` for `kms:*`. It is a
  resource policy, not an identity policy, so no rule reads it.
- No `aws_iam_policy` and no other `aws_cloudwatch_log_group`, `aws_kms_key` or
  `aws_dynamodb_table` exists in the four modules (`grep` of their `resource`
  lines).

The AWS-managed policies attached to the function role are
`aws_iam_role_policy_attachment` resources and are not policy documents in the
plan.

### The IAM allowlist

An Allow statement may use Resource `"*"` only when every action of the
statement is in this list. It is a fixed set in `policy/plan/iam.rego`; matching
ignores letter case. Each entry is one the root uses today. The reasons come
from the AWS Service Authorization Reference page of each service and from the
comment at `modules/lambda-http-api/main.tf:63-64`.

| Action | Used at | Why it needs `"*"` |
|---|---|---|
| `xray:PutTraceSegments` | `modules/lambda-http-api/main.tf:70` | The action lists no resource type, so `Resource` can only be `"*"`. |
| `xray:PutSpans` | `modules/lambda-http-api/main.tf:70` | Same: no resource type. |
| `xray:PutSpansForIndexing` | `modules/lambda-http-api/main.tf:70` | A permission-only action with no resource type. |
| `s3:ListAllMyBuckets` | `modules/observability/main.tf:461` | The action lists no resource type. The canary needs it to find its artifacts bucket. |
| `cloudwatch:PutMetricData` | `modules/observability/main.tf:461` | The only resource type the action lists, `dataset`, is not required, and the module does not use it. AWS offers the condition key `cloudwatch:namespace` to narrow it; the module does not set one. |

`cloudwatch:PutMetricData` is the one entry the module could narrow. It is on the
list because the live canary policy has it, and removing it would fail every
plan that includes it. A later change in `greeter-infra-modules` can add the
condition, and the entry can then be dropped.

## Decisions

### D1. What a rule reads, and the table encryption rule

A rule reads `resource_changes[]` entries with `mode` `managed` and the checked
`type`, and reads `change.after`. It skips an entry whose `after` is not an
object, which is a plain delete. A create, update, replace or no-op (an imported
or unchanged resource) is checked, so a plan judges the configuration as it
would be after apply, including resources the pull request does not touch. I
confirmed with a hand-made plan and conftest 0.71.1 that a delete is skipped, a
known `0` is denied and an unknown value passes.

The table encryption rule, `dynamodb-sse-enabled`, asks only that
`server_side_encryption` is present with `enabled` `true`. `kms_key_arn` is
optional: the AWS-managed key `aws/dynamodb` is KMS encryption, and the module
uses it on purpose (`modules/dynamodb-counter/main.tf:2-3`, `checkov:skip` on
line 5). Decision of the user, recorded here; an earlier draft required a
`kms_key_arn` and failed both live tables.

### D2. A rule denies only a known value

A helper in `policy/plan/lib/plan.rego` answers "is this path unknown" from
`change.after_unknown`, walking the path one key or index at a time. A path is
unknown when it or any prefix of it is `true` there. A rule denies when the value
is known and wrong, and a known absent value (`null` with the path not unknown)
is wrong. A whole block that is unknown (`point_in_time_recovery: true`) passes.
Terraform marks nested block attributes as, for example,
`server_side_encryption: [{"enabled": true}]`; the helper handles that shape.
The scenarios build their plans by hand, so the real shape is first seen on a
real plan (tasks 3.6).

An IAM `policy` that is unknown as a whole passes, because `jsonencode` with an
unknown part makes the whole string unknown. A known `policy` string that is not
valid JSON is not judged (nothing is denied), because the provider validates the
JSON at plan time. This is a gap a later rule can close.

### D3. Rule ids and messages

Eight ids: `dynamodb-deletion-protection`, `dynamodb-point-in-time-recovery`,
`dynamodb-sse-enabled`, `kms-key-rotation`, `log-group-retention`,
`log-group-kms-key`, `iam-wildcard-resource`, `iam-not-action-or-resource`. A
rule is `deny contains msg if { ... }` in `package main` with
`msg := sprintf("%s: %s", [id, printable(rc.address)])` and a constant id, where\n`printable` replaces each character outside printable ASCII by `?`, as\n`bin/tf-plan-check` does for addresses (Security considerations S7). `package main` is
the namespace conftest evaluates by default, so no `--namespace` flag is needed.
Helpers sit in `package lib.plan` and are imported. conftest 0.71.1 defaults to
Rego v1, so rules use `if` and `contains`. The scenario "Every policy has a unit
test file" lists the ids, so a ninth or a renamed one fails a test.

### D4. IAM evaluation

`aws_iam_policy` and `aws_iam_role_policy` hold `after.policy`. An `aws_iam_role`
holds `after.inline_policy`, a list of blocks each with a `policy` string, each
with its own unknown check. A policy is `json.unmarshal`ed, `Statement` is made a
list when it is one object, and `Action` and `Resource` are made lists when they
are strings. A statement counts as an Allow unless its `Effect` is exactly `Deny`, so a\nlower-case, misspelled or missing `Effect` is checked too (S3). Resource equal to the string
`"*"`, alone or in a list, is the wildcard. `arn:aws:*`, an account wildcard and
`Condition` are not judged. A statement with Resource `"*"` fails when any of its
actions, lowercased, is not in the allowlist, so `*` and `xray:*` always fail.
The message names the resource that holds the policy, once, however many
statements fail. `NotAction` or `NotResource` in an Allow gives one
`iam-not-action-or-resource` message for that resource. `assume_role_policy`, a
KMS key `policy` and `aws_iam_role_policy_attachment` are not read.

### D5. `bin/install-conftest`

A Ruby script in the style of the other `bin/` scripts: `# frozen_string_literal:
true`, standard library only, RuboCop clean. It uses the system `curl`, `tar` and
`uname`, found on `PATH`, so the tests can stub them; it computes the hash with
`Digest::SHA256`. It reads no pinned value from the environment.

1. `uname -s` and `uname -m`. `Darwin`: look for an executable `conftest` on
   `PATH`; exit 0 if found, else print
   `bin/install-conftest: conftest is not on PATH; run: brew install conftest` to
   stderr and exit 1. Nothing else happens on macOS.
2. Linux with `x86_64`: needs `RUNNER_TEMP` and `GITHUB_PATH`, else
   `bin/install-conftest: RUNNER_TEMP and GITHUB_PATH must be set`. Any other
   system or machine prints
   `bin/install-conftest: only Linux x86_64 and macOS are supported`.
3. Remove `<RUNNER_TEMP>/conftest` if it exists (a symlink is removed, not
   followed) and create it again, then download with `curl --fail --silent
   --show-error --location --proto '=https' --proto-redir '=https' --tlsv1.2
   --max-time 120 --max-filesize 104857600 --output
   <RUNNER_TEMP>/conftest/<archive> <url>` (S4). A failure prints
   `::error::the conftest archive could not be downloaded` on stdout, exit 1.
4. Compare `Digest::SHA256` of the file with the pinned value. A mismatch removes
   the archive and prints
   `::error::the conftest archive does not match its pinned SHA-256`, exit 1.
5. `tar -xzf <archive> -C <RUNNER_TEMP>/conftest conftest` (only that member),\n   remove the archive,
   append `<RUNNER_TEMP>/conftest` to `GITHUB_PATH`.

The binary ends at `$RUNNER_TEMP/conftest/conftest`. `policy-on-pull-request`
calls it by that path, so the path is part of this change's contract.

The test of a matching archive runs a copy of the script with the pinned hash
replaced by that of the fixture, and a separate example asserts the pinned value
in the real script. I did not download the archive, so I did not check the
SHA-256 against the release. The first run of the script in the `Terraform` job
shows it (Open questions 1). Talisman may flag the 64-character hex string; if
it does, the user decides what to allow, and the agent does not edit
`.talismanrc`.

### D6. `bin/tf-check`

Two new checks run first, before the Terraform checks, because they are cheap and
a missing tool should fail in a second, not after `terraform init`:

1. The scan. Read every file under `policy/` (recursively, any extension) as text
   and match, per file: `\bhttp\s*\.\s*send\b`, `\bopa\s*\.\s*runtime\b`,
   `\bnet\s*\.\s*lookup_ip_addr\b` and `(?<![\w.])trace\s*\(`. A match prints
   `tf-check: policy/<path> uses <builtin>` on stderr and exits 1. Comments and
   strings count, because the scan does not parse Rego: a word that must be
   rewritten is cheaper than a parser to maintain. `conftest --capabilities` can
   restrict builtins at compile time, which is stronger than text, but needs a
   capabilities file that lists every other builtin, produced by `opa
   capabilities`. Not chosen.
2. `conftest verify --policy policy/plan`, run with the `NO_AWS` environment
   like every other check. `conftest` not on `PATH` prints
   `tf-check: conftest is not installed; run: brew install conftest` and exits 1.
   A failing verify prints `tf-check: policy verify failed` and exits 1. It
   prints `tf-check: policy verify` before it runs, as each check prints its own
   line.

I confirmed that `conftest verify` on a directory with no test files exits 0 with
"0 tests". The unit-test-file requirement is therefore enforced by the scenario
"Every policy has a unit test file", not by conftest.

The `Terraform` job already runs `bin/tf-check`. The new step `Install conftest`
(`run: bin/install-conftest`, no `uses`, no `env`) before it is what makes
`conftest verify` run in CI. There is no second verify step.

### D7. Tests and rollout

Each scenario is one RSpec example with `requirement:` and `scenario:` metadata.
The `_test.rego` files are the unit tests of the policies and carry no scenario
tag. Examples that need conftest carry `terraform: true`, so `spec_helper.rb`
skips them unless `GREETER_TERRAFORM_TESTS=1`, as the Terraform test examples
are. The `Terraform` CI job runs `rspec --tag terraform` with that variable and
now has conftest. A plan JSON builder in `spec/support/` makes each case.

This change goes first and alone. A pull request that adds the policy step to
`plan.yml` changes a relevant path, so both plan checks plan it against a base
without `policy/`, and would fail on the pull request that adds the policies.
This change touches no relevant path (`bin/tf-check`, `ci.yml`, `bin/install-conftest`
and `policy/` are not in the list), so both plan checks pass without a plan.

### D8. Existing example that changes

`spec/bin/tf_check_spec.rb` puts fake `terraform`, `tflint` and `checkov` in
front of the real `PATH` (examples at lines 48 and 65). With `conftest` as the
first check it would call the real one. The user decided that it uses a fake
`conftest` on `PATH` like the other fakes. The edit adds that fake, and changes
an expectation only if the new first call breaks the log-order assertion, and
then I say so first. The user opens the test guard for it.

## Security considerations

Review of this change, `#security-review`. Evidence is marked: "reproduced"
means I ran it here; "read" means I read source or documentation; "not run"
means I could not run it. Dispositions: **fix** has a task in `tasks.md`
groups 1 and 2, **decision** has a task in group 4 that waits for the user, **accepted**
needs no code.

What an attacker controls. A pull request author controls the plan input (the
Terraform in the head), the head's copy of `bin/`, `policy/` and the
workflows in this change's own CI job, and the bytes of any file the job
downloads. They do not control the base checkout, which is what
`policy-on-pull-request` reads.

| # | Finding | Severity | Disposition |
|---|---|---|---|
| S1 | A rule passes any unknown value, so an author can hide a bad value. | High | decision (4.1) |
| S2 | Coverage gaps: other policy carriers, other broad forms of `*`. | Medium | decision (4.2) |
| S3 | Only `Effect` exactly `Allow` was checked. | Low | fix (1.1, 2.1) |
| S4 | `bin/install-conftest`: redirects, size, stale directory, extra members. | Low | fix (1.3, 2.2) |
| S5 | The CI `Terraform` job runs the author's scripts and policies. | Low | accepted, kept by a test |
| S6 | The builtin scan is a lint, and `print` is not on its list. | Low | decision (4.3) |
| S7 | A resource address from the plan flows into a message. | Low | fix (1.1, 2.1) |
| S8 | A plan with no `resource_changes` passes with no denial. | Low | accepted |
| S9 | A malformed known value is not judged. | Low | fix (1.1) |

**S1. Unknown passes (requirement "A rule denies only a known value").** A
value that depends on something created in the same plan is unknown, and
Terraform's `jsonencode` of a document with one unknown part is unknown as a
whole (read, Terraform documentation; not run, I cannot plan). An author can
therefore put `Resource = "*"` and one reference to a new resource's attribute
in the same IAM policy, and `iam-wildcard-resource` passes at plan time and
the policy is applied with `"*"`. The same holds for `retention_in_days`,
`enable_key_rotation` and the other rules. This is the requirement as you
wrote it; I did not change it. The compensating control is that the rules run
again on every later plan, when the applied values are known: a bad value then
denies, so it is found on the next pull request that plans, after the damage.
Recommended follow-up, no code in this change: run `conftest test` on the plan
of `drift.yml` (and optionally `cd.yml`) so a bad applied value is reported
at the next drift run, which does not need a pull request. Task 4.1 asks you
whether to open that change. A stricter alternative, which needs a new
requirement, is to deny an unknown IAM `policy`; it fails every plan that
builds a policy from a new resource, which this repository's modules do, so I
do not recommend it.

**S2. Coverage gaps (requirement "Plan policies in policy/plan…").** The
rules do not read: `aws_iam_user_policy`, `aws_iam_group_policy` and other
inline policy resources; `aws_iam_role_policy_attachment`,
`aws_iam_user_policy_attachment` and `aws_iam_policy_attachment` with a broad
managed policy such as `arn:aws:iam::aws:policy/AdministratorAccess`; and
Resource values that are broad but not exactly `"*"`, such as
`arn:aws:s3:::*`. An author can use any of them to pass. This follows the
requirement as written (three carriers, exact `"*"`). Task 4.2 asks whether to
extend it; each extension is a new rule id, a scenario and a test.

**S3. Effect.** IAM accepts only `Allow` and `Deny`, but a rule that checks
`Effect == "Allow"` fails open if that ever changes or the provider passes the
document through unvalidated. Fix: a statement counts as an Allow unless its
`Effect` is exactly `Deny` (design D4). The scenario "Resource star is
allowed only for allowlisted actions" has the three odd-`Effect` runs.

**S4. `bin/install-conftest`.** The SHA-256 check is the integrity control: a
wrong or swapped archive fails closed before anything is unpacked. Four
hardening points, all in the script:
- `curl --proto '=https'` limits the first request; `--proto-redir '=https'`
  limits redirects (the flag exists in curl 8.7.1, reproduced with
  `curl --help all`; I did not test the default for redirects). Add it.
- A download of unbounded size or time can hang a job. Add `--max-time` and
  `--max-filesize`.
- `$RUNNER_TEMP/conftest` is on `PATH` after the step, ahead of the system
  directories. A stale file or a symlink there on a self-hosted runner would be
  found first. The script removes the directory and creates it again, and
  unpacks only the member `conftest`, so the directory holds one file. The
  scenario has an archive with members `other` and `curl`.
- GitHub-hosted runners are fresh, so the stale-directory case matters only on
  a self-hosted runner. I kept the fix because it costs three lines.

**S5. The `Terraform` job runs the author's code.** On a pull request the job
runs the head's `bin/tf-check`, `bin/install-conftest` and `policy/`, so an
author can remove the scan or call `http.send`. The job has `contents: read`,
no secret, no environment, no AWS credentials action and no `id-token`, and
`GITHUB_TOKEN` is passed only to the two `tflint --init` steps, not to the
`bin/tf-check` step (read, `ci.yml` lines 358 to 371). So there is nothing for
that code to take. The scenario "The CI job installs conftest before it runs
the checks" already asserts that list; it is the control, and any future
secret in that job breaks the assumption. Accepted.

**S6. The builtin scan.** I tried to hide `http.send` from the scan with a
newline before the dot, a newline after the dot and a comment between the
tokens. conftest 0.71.1 rejects each with a parse error (reproduced), and the
scan's `\s*` matches the forms Rego accepts, so I found no evasion. The scan is
still a lint in a job the author controls (S5), not a boundary. Its list does
not include `print`, which writes values to stderr: in `policy-on-pull-request`
that stderr goes to a file, and here it reaches only test output. Task 4.3 asks whether to add `print` to the list.

**S7. Messages and addresses.** A message holds the resource address, which
the author controls through module names and `for_each` keys. Terraform quotes
keys in addresses, so a newline should appear escaped, but I could not check
that, so the policy does not rely on it: `printable` replaces each character
outside printable ASCII by `?`, so a message cannot hold a newline or an escape
character and cannot forge a second denial line. In this change no message is
printed to a log. `policy-on-pull-request` filters again with a pattern and
prints inside stop-commands.

**S8. Input shape.** `conftest test` on a JSON without `resource_changes`
exits 0 with no denial (reproduced with `{"resource_changes":[]}`; a file with no such key I did not run). Nothing in this change runs it on a real plan. In
`policy-on-pull-request` the gate runs `bin/tf-plan-check --pull-request`
on the same file, which exits 2 when `resource_changes` is not a list, so the
job fails. Accepted; `policy-on-pull-request` must keep that gate step.

**S9. Malformed known values.** A known value of an unexpected type (a
`policy` that is not a string or not valid JSON, a `Statement` that is a
string, an `Action` that is a number) makes the Rego expression undefined, so
the rule does not deny. IAM and the provider reject such documents, so this is
not a bypass of the live result, but the behaviour should be a stated
test, not an accident. Tests in 1.1 check that such inputs raise no error and
produce no denial.

What I checked and found sound: the hash is compared after the download and
before `tar` runs, the messages are fixed `::error::` text with no value, the
script reads no pinned value from the environment, nothing is passed through
`${{` into a `run` body in this change, and the `Terraform` job gets no new
permission or secret.

## Risks

- A rule that is wrong in a way that raises a Rego built-in error does not deny:
  OPA treats the expression as undefined, so the rule is silent. The unit tests
  and the scenarios are the guard. I did not test `--show-builtin-errors` or
  `--strict`, so the design does not use them.
- The rules judge the whole planned configuration, not only what a pull request
  changes. The table above is the check that nothing fails today; the real plan
  JSON is the check of the shapes (tasks 3.6).

## Open questions

1. **Does the pinned SHA-256 match the release archive?** I did not download it.
   The first run of `Install conftest` in the `Terraform` job shows it. A
   mismatch fails with the fixed message and nothing runs.
2. **Does the test guard cover `policy/**/*_test.rego`?** I did not check. If it
   does not, the Rego tests are editable without a prompt.
