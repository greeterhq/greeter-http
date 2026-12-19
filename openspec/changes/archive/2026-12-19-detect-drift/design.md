# Design

## Context

See proposal.md for why. Facts this design depends on:

- **The shared root** (`infra/terraform/shared`) composes three
  `github-oidc-role` modules at commit `2ea83ea` (greeter-infra-modules
  v0.1.0): `cd_prod_role`, `cd_stage_role` and `slo_report_role`. Each takes
  `role_name`, `description`, `oidc_provider_arn`, `subjects`, `policy_name`
  and `policy_json` (a file under `policies/`, checked by validations in
  `variables.tf`). The module builds the trust with `StringEquals` on the
  subject and the `sts.amazonaws.com` audience, and leaves path `/` and 3600
  seconds by default. The live roles are already imported; `imports.tf` keeps
  the four import blocks, which plan as no-ops now.
- **The SLO report role's subject** is
  `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`. A
  job on `main` with no `environment` sends it.
- **The CD policies** (`policies/cd-deploy-<env>.json`) hold the reads a plan
  of the service root needs in one environment, derived from its inventory and
  checked by `spec/support/cd_deploy_policy_check.rb` (`READS`). Since the
  archived change `read-composite-alarms` (applied, main `83a93a3`),
  `CloudWatchDescribeAlarms` allows
  `cloudwatch:DescribeAlarms` on `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`,
  because CloudTrail recorded the composite alarms' denial on that resource.
  `KmsForLambda` allows `kms:Decrypt` through Lambda: a refresh of the function
  reads its CMK-encrypted environment variables as the caller.
- **CD** (`cd.yml`) plans `release/infra/terraform/greeter-http` at the release
  commit with `-var-file=<env>.tfvars`, `lambda_zip=$GITHUB_WORKSPACE/tmp/lambda-release.zip`,
  `release_tag` and `root_ref`, and gates it with `bin/tf-plan-check --release`,
  whose output it writes to the job summary between ```` ```text ```` and
  ```` ``` ```` lines. State records `filename`, so a plan with another zip
  path shows a change. The root's outputs `release_tag` and `root_ref` record
  the last apply (deploy-with-terraform D2), and `table_name` names the table.
- **Deletion protection** is off on both tables today: both tfvars files set
  `table_deletion_protection = false`, the inventories record
  `DeletionProtectionEnabled: false`, and the terraform-stack spec and
  `logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl` pin
  `false`. No CD role has `dynamodb:UpdateTable`. D6 decides how it is turned
  on.
- **`bin/tf-plan-check --shared`** accepts only the adoption plan
  (`import 4, add 2, change 2, destroy 0`), so every later shared plan, such
  as read-composite-alarms', is reviewed by eye. With that change applied, a
  shared plan from main has no change but the ones this change adds.

## Goals / Non-Goals

**Goals:**
- A nightly, read-only plan of each environment that fails on any difference
  between the live resources, the state and the root CD last applied.
- The drift role cannot change anything, cannot take a lock, and cannot read
  the shared state.

**Non-Goals:**
- Reporting drift anywhere but the failed run and its job summary.
- Planning the shared root for drift.

## Decisions

### D1. The drift role: a fourth module in the shared root

`module "drift_role"` uses the same source, with `role_name =
var.drift_role_name` (`greeter-http-drift`), `policy_name` `greeter-http-drift`,
`subjects = var.drift_subjects`, and `policy_json` from `var.drift_policy_file`
(default `policies/drift.json`). It has no import block: the first apply
creates it. Its description is `Read-only drift detection for greeterhq/greeter-http`.
`shared.tfvars` sets `drift_subjects` to exactly the main-branch subject of the
SLO report role. `outputs.tf` gets `drift_role_arn`.

`drift_policy_file` has the same path validation as the other policy files,
the T4 validation (`Resource "*"` only for `logs:DescribeLogGroups`), the
wildcard-action, `NotAction` and `NotResource` validation, and one more: every
action's name starts with `Get`, `List` or `Describe`, or is `apigateway:GET`
or `kms:Decrypt`. That rules out `iam:PassRole`, every `Put`, `Update`,
`Create` and `Delete`, and `kms:Encrypt` and `kms:CreateGrant`.

Alternatives considered:
- Reuse the SLO report role. Rejected: it would gain read access to both
  states and every resource for a weekly metrics report.
- One drift role per environment, trusted per GitHub environment. Rejected:
  the plans are read-only, the job would need two environments with branch
  policies, and a per-environment subject changes nothing that the policy
  does not already limit.

### D2. `policies/drift.json`

One statement per kind of resource, each naming both environments' ARNs, in
the order of the CD policies:

| Sid | Actions | Resources |
| --- | --- | --- |
| `StateList` | `s3:ListBucket` | the state bucket, `StringLike` `s3:prefix` `greeter-http/stage.tfstate*` and `greeter-http/prod.tfstate*` |
| `StateObjects` | `s3:GetObject` | `greeter-http/stage.tfstate`, `greeter-http/prod.tfstate` |
| `LambdaRead` | the CD `LambdaRead` actions | both functions |
| `LambdaLayer` | `lambda:GetLayerVersion` | the ADOT layer version both use |
| `IamRead` | the CD `IamRead` actions | both function roles and both canary roles |
| `KmsRead` | the CD `KmsRead` actions | both keys |
| `KmsDecryptForLambda` | `kms:Decrypt` | both keys, `StringEquals` `kms:ViaService` `lambda.eu-west-2.amazonaws.com` |
| `DynamoDbRead` | the CD `DynamoDbRead` actions (`dynamodb:DescribeTable` among them) | both tables |
| `LogsRead` | `logs:ListTagsForResource` | the four log groups |
| `LogsDescribe` | `logs:DescribeLogGroups` | `*` (T4) |
| `ApiRead` | `apigateway:GET` | both APIs and their sub-resources |
| `SnsRead` | the CD `SnsRead` actions | both topics |
| `CloudWatchAlarms` | `cloudwatch:ListTagsForResource` | the 18 alarm ARNs |
| `CloudWatchDescribeAlarms` | `cloudwatch:DescribeAlarms` | `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, exactly as in the CD policies |
| `CloudWatchSloDashboard` | `cloudwatch:GetDashboard` | both dashboards |
| `CanaryBucketRead` | the CD `CanaryBucketRead` actions | both canary buckets |
| `CanaryRead` | the CD `CanaryRead` actions | both canaries |

No `.tflock` object: the plan runs with `-lock=false`, and an S3 lock file is
written with `PutObject`, which the role does not have. `kms:Decrypt` is kept
because the function's refresh decrypts its environment variables as the
caller; without it the plan fails. `spec/support/drift_policy_check.rb` builds
the expected reads from `CdDeployPolicyCheck.resources` of both environments
and `READS`, so the drift policy and the CD policies cannot disagree.

### D3. `drift.yml`

```yaml
on:
  schedule:
    - cron: '41 2 * * *'
  workflow_dispatch:
permissions: {}
concurrency:
  group: drift
  cancel-in-progress: false
jobs:
  drift:
    if: github.ref == 'refs/heads/main'
    strategy: { fail-fast: false, matrix: { environment: [stage, prod] } }
    permissions: { id-token: write, contents: read }
```

Steps, per environment, with `ROOT=infra/terraform/greeter-http` and every
value through `env:`:

1. checkout main, `fetch-depth: 0`, `persist-credentials: false`: the tools
   and the history for the ancestry check;
2. `ruby/setup-ruby` and `hashicorp/setup-terraform` at the SHAs and version
   cd.yml uses, `terraform_wrapper: false`;
3. a step with `ROLE_ARN: ${{ vars.AWS_DRIFT_ROLE_ARN }}` in its env that
   fails with a fixed `::error::` message when it is empty, then
   `aws-actions/configure-aws-credentials` with `${{ vars.AWS_DRIFT_ROLE_ARN }}`;
4. init main's root with `-backend-config=backend/<env>.hcl -lockfile=readonly`;
5. read `release_tag`, `root_ref` and `table_name` with `terraform output -raw`
   and check them: the tag is `v<major>.<minor>.<patch>`, the ref is 40
   lowercase hex characters and `git merge-base --is-ancestor "$ref" origin/main`
   succeeds, the table name matches `^greeter-http-<env>-`. A failure prints a
   fixed `::error::` message without the value;
6. checkout `root_ref` into `release/`, `persist-credentials: false`;
7. `bin/package-lambda "$TAG" "$GITHUB_WORKSPACE/tmp/lambda-release.zip"` with
   `GH_TOKEN: github.token`;
8. init `release/$ROOT` as in step 4;
9. plan:
   `terraform -chdir=release/$ROOT plan -lock=false -detailed-exitcode -input=false -no-color -var-file=<env>.tfvars -var "lambda_zip=..." -var "release_tag=$TAG" -var "root_ref=$REF" > tmp/drift-<env>.txt 2>&1`.
   Exit 0 writes "no drift" to the summary; 2 writes the changed addresses
   (`grep -E '^  # [^ ]+ '`, address only) and the `Plan:` line inside a fenced
   block and fails; 1 prints only the file's lines that start with `Error:`
   (`grep -E '^(│ )?Error:'`, no detail lines), writes "the plan failed" and
   fails. Nothing else from the file is printed to the log;
10. protection, `if: ${{ !cancelled() && steps.outputs.outcome == 'success' }}`:
    `aws dynamodb describe-table --table-name "$TABLE" --query Table.DeletionProtectionEnabled --output text`
    must print `True`.

Why main's root first: the outputs live in state, and reading them needs an
initialised backend, but not the release's root. Why plan the release's root:
the drift question is whether the live resources still match what CD applied,
and main may be ahead of the last release (S3 makes that safe). Why the same zip
path: state records `filename`, so any other path is a change.

The concurrency group is `drift`, not CD's `cd-deploy`: a pending run in a
shared group replaces another pending run, so a nightly run could cancel a
queued deploy (R2).

Alternatives considered:
- Plan main's root. Rejected: a merged but unreleased change would show as
  drift every night until the next release.
- `terraform plan -refresh-only`. Rejected: it reports only live-versus-state
  differences, not a configuration that no longer matches the live value.

### D4. `bin/tf-plan-check --shared` accepts the drift role plan

`TfPlanCheckShared` gets a second accepted shape. A plan passes when either
every adoption rule holds (as today) or: the only non-no-op changes are the
creates of `module.drift_role.aws_iam_role.this` and
`module.drift_role.aws_iam_role_policy.this`, nothing is imported, updated,
deleted or replaced. The summary line is unchanged. A failing plan is reported
against the shape it is closer to: with any import, the adoption shape;
otherwise the drift shape, so its lines name every resource but the two
creates. The header comment and the usage line say both shapes.

### D5. Tests and traceability

| Requirement | Test |
| --- | --- |
| The shared root adopts the GitHub OIDC roles by import (MODIFIED) | `spec/infra/terraform_shared_root_spec.rb`, updated; `spec/bin/tf_plan_check_shared_spec.rb` with the new fixture `spec/fixtures/tf_plan/shared-drift-role.json`; `role-settings-and-trust-match-the-decided-roles.tftest.hcl`, updated |
| The drift role can only read both environments' resources and service state | `spec/infra/drift_policy_spec.rb` with `spec/support/drift_policy_check.rb`; `the-drift-policy-is-read-only.tftest.hcl` and `a-write-in-the-drift-policy-fails-the-plan.tftest.hcl` with fixtures in `tests/fixtures/` |
| A nightly workflow plans each environment with the drift role | `spec/workflows/drift_workflow_spec.rb` |
| Drift fails the job and is summarised without values | `spec/workflows/drift_workflow_spec.rb`, running the plan step with stub `terraform` in `spec/fixtures/drift/bin/` |
| Each table must have deletion protection on | `spec/workflows/drift_workflow_spec.rb`, running the protection step with a stub `aws` |
| Every module input reproduces the live value (terraform-stack, MODIFIED) | `infra/terraform/greeter-http/tests/logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl`, updated to pin `true` without comparing with the inventory (D6) |
| The runbook turns on drift detection | `spec/docs/detect_drift_docs_spec.rb` |

The stubs are `#!/bin/sh`, and the step runs are sealed as in
`cd_terraform_deploy_spec.rb`: `unsetenv_others: true`, `PATH` the stub
directory then `/usr/bin:/bin`, a temporary `HOME`, and no `AWS_*`, `GH_*`,
`GITHUB_TOKEN` or proxy variable.

### D6. Deletion protection: turned on once by the user, then pinned

Decided by the user (R1). The user turns protection on once, from the
runbook, with their admin profile:
`aws dynamodb update-table --table-name <table> --deletion-protection-enabled`
for each environment's table, then checks that
`aws dynamodb describe-table --table-name <table> --query Table.DeletionProtectionEnabled --output text`
prints `True`. This change sets `table_deletion_protection = true` in
`stage.tfvars` and `prod.tfvars`, and the terraform-stack scenario "Logs,
table and API stage settings match the inventory" pins `true`. Release v0.5.34
ships that value: its CD plan finds the live table already protected, so the
table has no change and the gate shows `import 0, add 0, change 1, destroy 0`,
the Lambda only. No `terraform-deploy` delta and no new gate test are needed.

Why not CD: no CD role has `dynamodb:UpdateTable`, and none gets it. A CD plan
that changed the table would pass release mode and then fail at apply with
`AccessDenied`, possibly after the function update, leaving a half-applied
release. Why not a local `terraform apply`: it writes the local zip path to the
function's `filename` in state, and the next drift plan, which uses CD's path,
reports that as drift. The `update-table` call changes one setting, is
read-back checked, and leaves state and the function alone.

deploy-with-terraform D9 had planned a local apply from main gated by
`bin/tf-plan-check --release`; this decision replaces it.

A failing protection check is fixed the same way: the same `update-table`
command, then a manual run of `drift.yml`. It is never fixed by setting the
value to `false` or by a local apply.

## Security considerations

| ID | Severity | Finding | Disposition |
| --- | --- | --- | --- |
| S1 | Low | The drift role trusts the main-branch subject, which fixes the branch, not the workflow. Any workflow on `main` with `id-token: write` and no environment can assume it and read both environments' configuration and state (function environment variables, ARNs, tags). | Accepted: the role only reads, branch protection on `main` guards which workflows exist there, and the SLO report role has the same trust. No secret is in state (the alarm email is empty and sensitive, and the function environment holds configuration only). |
| S2 | Low | A plan's output holds attribute values, and an error's detail lines can quote them; the job log is readable by everyone with read access to the repository. | Needs code: the plan's stdout and stderr go only to `tmp/drift-<env>.txt`, which is never uploaded; on an error only its `Error:` lines are printed, and the summary gets only addresses and the `Plan:` line (D3 step 9). A test runs the step with a marker value (drift-detection, "No plan value reaches the log or the summary"). |
| S3 | Low | `root_ref` and `release_tag` come from state. Whoever can write state chooses which commit's root runs with the drift role's credentials, which could hold an `external` data source. | Needs code: both values are checked before use, `root_ref` must be an ancestor of `origin/main` (D3 step 5), and the tools come from main. The role is read-only, so such a root can read but not change anything. |
| S4 | Info | `-lock=false` lets the plan read state while CD applies, and report a change that is only in flight. | Accepted: CD's apply is one function update; a false report fails one run, and the next run is clean. |
| S5 | Info | One role reads both environments, unlike the CD roles. | Accepted: that is the job. It holds no write, so it adds no path from stage to prod. |
| S6 | Info | The drift role can describe every alarm in the account (`alarm:*`). | Accepted, as for the CD roles in read-composite-alarms R1: read-only, and CloudTrail shows no narrower resource works. |

Checklist items with no finding: no HTTP handler, telemetry, greeter-core or
event-payload change; no new secret (`GH_TOKEN` is `github.token` with
`contents: read`); every action is pinned by SHA and checked by
`bin/check-action-pins` and `spec/workflows/security_ci_spec.rb`.

## Risks / Trade-offs

- [R1, closed by D6] Deletion protection was off on both tables, so the
  protection step would have failed every night. The user turns it on once
  (D6) before `drift.yml` is enabled.
- [The inventory still records `DeletionProtectionEnabled: false`] → The
  inventory files stay the adoption snapshot and are not refreshed. The
  terraform-stack requirement says every module input equals the inventory
  except deletion protection, which is `true` (D6), and its test pins `true`
  without comparing it with the inventory.
- [After a prod roll-back, the next drift run reports the function] → "Roll
  back prod" keeps its local apply, which writes the local zip path to the
  function's `filename` in state. The next drift run of prod then reports
  `module.api.aws_lambda_function.this` with only `filename` changed. That is
  expected and clears at the next CD deploy, which writes CD's path again. The
  runbook says so; any other changed attribute is real drift.
- [R2] Two concurrent plans of one environment (drift and CD) are harmless,
  because the drift role takes no lock (S4).
- [The drift policy misses a read the plan makes] → The first run fails at the
  plan with `AccessDenied`, before anything else. The fix is as
  `policies/README.md` says: the exact ARN, unless CloudTrail shows the denial
  on a wildcard resource.
- [The release's root predates `release_tag`] → Not possible for a state CD
  wrote after deploy-with-terraform; a state without the outputs fails step 5
  with its fixed message.

## Migration Plan

The runbook section "Turn on drift detection", in this order:
1. merge;
2. plan the shared root from main and gate it with `bin/tf-plan-check --shared`
   (`import 0, add 2, change 0, destroy 0`);
3. apply it;
4. turn deletion protection on for both tables with
   `aws dynamodb update-table --deletion-protection-enabled` and check that
   `describe-table` prints `True` (D6);
5. cut release v0.5.34 and check that its "Plan gate" summary is
   `import 0, add 0, change 1, destroy 0` with only the Lambda listed;
6. set `AWS_DRIFT_ROLE_ARN` from the `drift_role_arn` output;
7. run `drift.yml` by hand and expect no drift and protection `True` in both
   environments.

To undo, disable `drift.yml`, revert, and apply the shared root again, which
deletes the role. Deletion protection stays on: turning it off is never part of
a roll-back.
