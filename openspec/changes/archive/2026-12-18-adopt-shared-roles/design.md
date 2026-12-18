# Design

## Context

See proposal.md for why. Facts this design depends on:

- **The live roles** (`infra/terraform/inventory/shared.json`):

  | | `greeter-http-cd-deploy` | `greeter-http-slo-report` |
  | --- | --- | --- |
  | Path, max session | `/`, 3600 | `/`, 3600 |
  | Description | `OIDC deploy role for greeterhq/greeter-http CD` | none |
  | Tags, managed policies | none | none |
  | Inline policy | `greeter-http-cd-deploy` (16 statements, the `sam deploy` set) | `greeter-http-slo-report` (`ReadSloMetrics`) |
  | Trust `sub` (`StringEquals`, with `aud` `sts.amazonaws.com`) | `...:environment:stage` and `...:environment:prod` | `...:ref:refs/heads/main` |

  Every subject has the immutable prefix
  `repo:greeterhq@343557488/greeter-http@1411751625`. The OIDC provider is
  `arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com`.
  `infra/cd-deploy-policy.json`, `infra/slo-report-policy.json`, `trust.json` and
  `infra/slo-report-trust-policy.json` equal the live documents.
  `greeter-http-cd-stage` does not exist; this change creates it.
- **The `github-oidc-role` module** (v0.1.0) has one `aws_iam_role` and one
  `aws_iam_role_policy`. It builds the trust from `subjects` with `StringEquals`
  on `aud` and `sub`: one subject as a string, several as a sorted list. It
  rejects subjects that do not start with `repo:` or that contain `*` or `${`.
  It rejects an `Allow` with `NotAction`. Its outputs are `role_arn` and
  `role_name` only.
- **What a Terraform test can see.** As in `adopt-terraform`, a test cannot
  read resources inside a module. It can read root variables, outputs, and
  files through `file()`. A failing root variable validation can be expected
  with `expect_failures`.
- **The service root's resources** (`adopt-terraform` D3): 33 per environment,
  across Lambda, IAM, CloudWatch Logs, API Gateway v2, DynamoDB, KMS, SNS,
  CloudWatch alarms and dashboards, S3 and Synthetics.
- **The state bucket** `greeterhq-tfstate-757721680185-eu-west-2` uses SSE-S3
  (AES256, set in Card 7 Part 2), so reading and writing state needs no KMS
  permission.

## Goals / Non-Goals

**Goals:**
- The shared root's first plan imports the four live resources, creates the
  stage CD role and its policy, and changes only the prod CD role's trust and
  inline policy: `import 4, add 2, change 2, destroy 0`.
- Each CD role can plan and apply a release of the service root in its own
  environment (a Lambda code update) and can do nothing else that changes AWS.
- A token for one environment cannot touch the other environment.

**Non-Goals:**
- Letting CD apply changes to resources other than the function. Those are
  applied by the user from main (D9).
- The drift role (change 2).
- Pointing the CD workflow's stage job at `greeter-http-cd-stage` (change 2).

## Decisions

### D1. Shared root layout

`infra/terraform/shared/`:

| File | Content |
| --- | --- |
| `versions.tf` | `required_version = "~> 1.17"`; aws `>= 6.0, < 7.0`; `backend "s3" {}` |
| `providers.tf` | `provider "aws"` with `region` and `allowed_account_ids = [var.account_id]`; no `default_tags` |
| `variables.tf` | the values of D2, each typed and described, with the validations of D4 |
| `main.tf` | `module "cd_prod_role"`, `module "cd_stage_role"` and `module "slo_report_role"`, source pinned to the SHA |
| `imports.tf` | the four import blocks of D3 |
| `outputs.tf` | `cd_prod_role_arn`, `cd_stage_role_arn`, `slo_report_role_arn` |
| `shared.tfvars` | live values from `shared.json`, and the decided stage role values |
| `backend/shared.hcl` | bucket `greeterhq-tfstate-757721680185-eu-west-2`, key `greeter-http/shared.tfstate`, region `eu-west-2`, `encrypt = true`, `use_lockfile = true` |
| `policies/cd-deploy-prod.json` | the prod Terraform deploy policy (D4) |
| `policies/cd-deploy-stage.json` | the stage Terraform deploy policy (D4) |
| `policies/slo-report.json` | moved from `infra/slo-report-policy.json`, unchanged |
| `policies/README.md` | moved from `infra/cd-deploy-policy.md` and `infra/slo-report-role.md`, rewritten for D4 |
| `.terraform.lock.hcl` | aws, `h1:` hashes for darwin_arm64 and linux_amd64 (user step) |
| `.tflint.hcl` | as the service root's, aws ruleset `0.50.0` |
| `tests/*.tftest.hcl`, `tests/fixtures/*.json` | D6 |

### D2. Inputs from tfvars, policies from files

The root variables are:
- `region`, `account_id` and `oidc_provider_arn`;
- for each of `cd_prod`, `cd_stage` and `slo_report`: `<role>_role_name`,
  `<role>_description`, `<role>_policy_name`, `<role>_subjects`;
- `cd_prod_policy_file`, `cd_stage_policy_file` and `slo_report_policy_file`,
  which default to the files in `policies/`.

The values in `shared.tfvars`:
- `cd_prod_*`: the live name `greeter-http-cd-deploy`, description, and policy
  name `greeter-http-cd-deploy`; subjects exactly
  `["<prefix>:environment:prod"]`.
- `cd_stage_*`: name `greeter-http-cd-stage`, policy name
  `greeter-http-cd-stage`, description
  `OIDC deploy role for greeterhq/greeter-http CD (stage)`; subjects exactly
  `["<prefix>:environment:stage"]`. Path `/` and 3600 seconds, as the prod
  role.
- `slo_report_*`: the live values, unchanged.

`main.tf` passes `policy_json = file("${path.module}/${var.<role>_policy_file}")`.
The tests can point a variable at a fixture, so a T4 or T5 violation is caught
by a validation the real plan also runs.

Each CD role has one subject, so the module writes `sub` as a string and there
is no subject order to compare.

### D3. Four import blocks; the stage role is created

| Address | Import id |
| --- | --- |
| `module.cd_prod_role.aws_iam_role.this` | `var.cd_prod_role_name` |
| `module.cd_prod_role.aws_iam_role_policy.this` | `"${var.cd_prod_role_name}:${var.cd_prod_policy_name}"` |
| `module.slo_report_role.aws_iam_role.this` | `var.slo_report_role_name` |
| `module.slo_report_role.aws_iam_role_policy.this` | `"${var.slo_report_role_name}:${var.slo_report_policy_name}"` |

`module.cd_stage_role` has no import block. Its role and inline policy are the
only resources the first apply creates. The OIDC provider is not imported. The
module only references it.

### D4. Each CD role's Terraform deploy policy

Each environment `<env>` (`stage` or `prod`) has its own policy file. Each
holds one statement per service. Every resource is an exact ARN from that
environment's inventory, `infra/terraform/inventory/greeter-http-<env>.json`. No statement
names a resource of the other environment. There are no `*` actions and no
resource wildcards, except where noted.

| Sid | Actions | Resources |
| --- | --- | --- |
| `StateRead` | `s3:ListBucket` | the state bucket, with `StringLike` `s3:prefix` `greeter-http/<env>.tfstate*` |
| `StateObjects` | `s3:GetObject`, `s3:PutObject` | `greeter-http/<env>.tfstate` and `greeter-http/<env>.tfstate.tflock` |
| `StateLocks` | `s3:DeleteObject` | `greeter-http/<env>.tfstate.tflock` only |
| `LambdaRead` | `lambda:GetFunction`, `GetFunctionConfiguration`, `GetFunctionCodeSigningConfig`, `GetPolicy`, `ListVersionsByFunction`, `ListTags`, `GetRuntimeManagementConfig`, `GetFunctionRecursionConfig` | the function ARN |
| `LambdaDeploy` | `lambda:UpdateFunctionCode`, `lambda:UpdateFunctionConfiguration` | the function ARN |
| `LambdaLayer` | `lambda:GetLayerVersion` | the ADOT layer version ARN in the inventory |
| `PassFunctionRole` (T5) | `iam:PassRole` | the function role ARN only, with `StringEquals` `iam:PassedToService` `lambda.amazonaws.com` |
| `IamRead` | `iam:GetRole`, `GetRolePolicy`, `ListRolePolicies`, `ListAttachedRolePolicies` | the function role and canary role ARNs |
| `KmsRead` | `kms:DescribeKey`, `GetKeyPolicy`, `GetKeyRotationStatus`, `ListResourceTags` | the key ARN |
| `KmsForLambda` | `kms:Decrypt`, `kms:Encrypt` | the key ARN, with `StringEquals` `kms:ViaService` `lambda.eu-west-2.amazonaws.com` |
| `KmsGrantForLambda` | `kms:CreateGrant` | the key ARN, with `StringEquals` `kms:ViaService` `lambda.eu-west-2.amazonaws.com` and `Bool` `kms:GrantIsForAWSResource` `true` |
| `DynamoDbRead` | `dynamodb:DescribeTable`, `DescribeContinuousBackups`, `DescribeTimeToLive`, `ListTagsOfResource` | the table ARN |
| `LogsRead` | `logs:ListTagsForResource` | the two log group ARNs |
| `LogsDescribe` (T4) | `logs:DescribeLogGroups` | `*` |
| `ApiRead` | `apigateway:GET` | `arn:aws:apigateway:eu-west-2::/apis/<id>` and `/apis/<id>/*` |
| `SnsRead` | `sns:GetTopicAttributes`, `sns:ListTagsForResource` | the topic ARN |
| `CloudWatchAlarms` | `cloudwatch:DescribeAlarms`, `cloudwatch:ListTagsForResource` | the 9 alarm ARNs |
| `CloudWatchSloDashboard` | `cloudwatch:GetDashboard` | the dashboard ARN |
| `CanaryBucketRead` | `s3:ListBucket` (the provider's existence check), and the `s3:GetBucket*` reads and `s3:Get*Configuration` reads that `aws_s3_bucket` and its configuration resources use, each named | the canary bucket ARN only |
| `CanaryRead` | `synthetics:GetCanary`, `synthetics:ListTagsForResource` | the canary ARN |

Why each choice:
- **One role per environment (S6):** a `stage` token gets only the stage role,
  and the stage policy names no prod ARN, so stage cannot reach prod. Prod's
  required reviewers then guard everything the prod role can do.
- **T4 list:** `logs:DescribeLogGroups`, because it has no resource-level
  scope. T4 means a `Resource` of exactly `"*"`; a scoped ARN that ends in a
  wildcard, such as `arn:aws:apigateway:eu-west-2::/apis/<id>/*`, is not T4.
  Any other statement with `Resource` `"*"` fails the validation on the policy
  file variable.
- **T5 (S7):** each role passes only its own function role, and only to
  Lambda. CD never updates the canary (no `synthetics:UpdateCanary`), so it
  never passes a canary role. The canary role stays in `IamRead`, because a
  refresh reads it.
- **State scope:** each role reads and writes only its own environment's state
  and lock file. Neither can read or write `greeter-http/shared.tfstate`, so
  neither can change the state of the root that defines its own role. No KMS
  statement is needed for state, because the bucket uses SSE-S3.
- **KMS:** Lambda needs `kms:Encrypt` and `kms:CreateGrant` from the caller to
  update the CMK-encrypted environment variables. It needs `kms:Decrypt` so
  that a refresh reads them back. The `kms:ViaService` condition limits all
  three to calls made through Lambda, and `kms:GrantIsForAWSResource` limits
  grants to those Lambda makes (S8). The grant gets its own statement,
  `KmsGrantForLambda`: `kms:GrantIsForAWSResource` is present only on grant
  requests, and IAM treats a condition key missing from the request as not
  matching, so on one shared statement `kms:Encrypt` and `kms:Decrypt` would
  always be denied.
- **No deletes:** the only delete is `s3:DeleteObject` on the role's own lock
  file, which S3 locking needs to release a lock (decision S2 of
  `retain-stack-resources`).
- **No `dynamodb:UpdateTable`:** change 2's one-time deletion-protection update
  is applied by the user from main (Open Questions).

The validations on `cd_prod_policy_file` and `cd_stage_policy_file` enforce:
- the path starts with `policies/` or `tests/fixtures/` and contains no `..`
  (S9);
- T4: every statement whose `Resource` is exactly `"*"` holds only T4-list
  actions;
- T5: `iam:PassRole` is only on exactly that environment's function role ARN,
  and always with `StringEquals` `iam:PassedToService` `lambda.amazonaws.com`;
- no action contains `*`, and no `NotAction` or `NotResource` is used.

The function role ARN each validation compares with is a root variable per
environment, `cd_<env>_function_role_arn`, set in `shared.tfvars` from the
environment's inventory.

### D5. Shared plan gate (`bin/tf-plan-check --shared`)

The existing adoption mode stays the default and is unchanged. The `--shared`
mode reuses the counting, the failure-line format and the rule that it never
prints a plan value. It passes only when:
- the four addresses of D3 are each imported;
- the only updates are on `module.cd_prod_role.aws_iam_role.this`, whose only
  changed attribute is `assume_role_policy` (the stage subject removed), and on
  `module.cd_prod_role.aws_iam_role_policy.this`, whose only changed attribute
  is `policy`;
- the only creates are `module.cd_stage_role.aws_iam_role.this` and
  `module.cd_stage_role.aws_iam_role_policy.this`;
- no action is a delete or a replace;
- `module.slo_report_role`'s role and policy have no change.

It then prints `plan-check: import 4, add 2, change 2, destroy 0`. Anything
else is a failure line naming the address and the action or the attributes. A
different check was considered: reviewing the plan by eye with no gate.
Rejected, because the adoption gate already proved that a mechanical rule
catches the import side effects a reviewer misses.

### D6. Tests and traceability

Requirement slugs used in the `requirement:` metadata:
- `the-shared-root-adopts-the-github-oidc-roles-by-import` (import)
- `each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more` (policy)
- `each-cd-role-can-only-read-its-own-environment-s-slo-resources` (SLO read)

| Requirement | Scenario | Test |
| --- | --- | --- |
| import | All three roles use the pinned module; the shared state has its own key; four import blocks hold the live ids | `spec/infra/terraform_shared_root_spec.rb` (static) |
| import | Role settings and trust match the decided roles | `infra/terraform/shared/tests/role-settings-and-trust-match-the-decided-roles.tftest.hcl` |
| import | The adoption plan passes the shared gate; any other change fails the shared gate | `spec/bin/tf_plan_check_shared_spec.rb`, fixture `spec/fixtures/tf_plan/shared-adoption.json` (4 imports, 2 creates, the 2 prod updates), plus one mutated fixture per failure case |
| policy | T4 pass and fail; T5 pass and fail | four `.tftest.hcl` files. The pass ones plan with both real policy files. The fail ones use fixture policies and `expect_failures` on the CD policy file variable: T4 with `lambda:UpdateFunctionCode` on `*`; T5 with `role/greeter-http-*`, the other environment's function role, a canary role, and the own function role without the condition |
| policy | The function role variables match the inventories | `spec/infra/terraform_shared_root_spec.rb` (static), comparing `shared.tfvars` with `greeter-http-prod.json` and `greeter-http-stage.json` |
| policy | Every root resource can be read; Lambda updates are limited to its own function; state access is limited to the service state; no delete, create or wildcard action is allowed | `spec/infra/cd_deploy_policy_spec.rb`, reading each policy file with its environment's inventory |
| SLO read, and the modified slo-iam-policies requirements | all their scenarios | `spec/infra/slo_iam_spec.rb` and `spec/support/slo_iam_check.rb`, updated for two policy files |
| import | All three roles use the pinned module (the lock file locks only aws) | `spec/infra/terraform_shared_root_spec.rb` (static) |
| live-docs-traceability "Every requirement has a tagged test" | A requirement removed by an active change needs no tagged test | `spec/trace_check_spec.rb` with `spec/fixtures/trace_check/removed/`; the logic is `RepoTrace::Check` in `spec/support/repo_trace/check.rb` |
| terraform-stack "Local Terraform checks" | all its scenarios | `spec/bin/tf_check_spec.rb`, `spec/infra/terraform_root_spec.rb`, `spec/workflows/terraform_job_spec.rb`, updated |

Each Terraform test file is traced by one example in
`spec/infra/terraform_shared_tests_spec.rb`, tagged `terraform: true`, which
runs it with `-var-file=shared.tfvars`. Every file declares
`mock_provider "aws"` and overrides the four import targets.

Specs removed, with the reason:
- `spec/infra/cd_trust_policy_spec.rb`: it reads `trust.json`, which is removed.
  The CD trust is now the subjects in `shared.tfvars`, checked by the
  role-settings Terraform test and by the shared plan gate on the real plan.
- `spec/infra/cd_deploy_policy_names_spec.rb`: it checks the `sam deploy`
  policy's stack-name ARNs. The new policies name no stack, and
  `spec/infra/cd_deploy_policy_spec.rb` checks every ARN against the
  inventories.
- `spec/fixtures/slo/cd-deploy-policy-others.json`: the frozen copy of the old
  statements, which the removed requirement used.

### D7. `bin/tf-check` covers both roots

`bin/tf-check` runs the same six checks for `infra/terraform/greeter-http`
(tests once per tfvars file), then for `infra/terraform/shared` (tests with
`shared.tfvars`). Each step is printed as `tf-check: <root> <check>`, and the
script stops at the first failure. The CI job also installs the tflint ruleset
for the shared root, using the same token-scoped step.

### D8. Rehearsal and apply

The user runs these steps, from the repo root, with the account's admin
credentials:
1. a check that the `stage` and `prod` GitHub environments allow only `main`
   and `v*` tags, with `gh api repos/greeterhq/greeter-http/environments/<env>`
   (S11);
2. a rehearsal plan of the shared root with `-out="$PWD/tmp/shared.tfplan"`;
3. `bin/tf-plan-check --shared`, which must print
   `import 4, add 2, change 2, destroy 0`;
4. a review of the prod trust diff and both CD policies;
5. the apply, from main;
6. a check of both new policies with `aws iam simulate-principal-policy` on
   `greeter-http-cd-deploy` and on `greeter-http-cd-stage`, for every action
   and resource of its D4 policy and a refresh-only sample of the reads, plus
   a sample of the other environment's ARNs that must be denied. It is
   read-only. Neither CD role can be assumed from a workstation (S10), so the
   full proof is change 2's first CD plan in each environment.

The runbook's "Adopt the shared roles" section gives the commands, a check
after each step, and the recovery.

### D9. What the CD roles can no longer do

After the apply, neither CD role can change any resource but its own
environment's Lambda function, and `greeter-http-cd-deploy` no longer accepts a
stage token. Any other root change must be applied by the user from main. This
includes alarms, the dashboard, the canary and the table, and change 2's
deletion-protection update.

## Security considerations

| ID | Severity | Finding | Disposition |
| --- | --- | --- | --- |
| S1 | Medium | The CD role's current policy can delete every stack resource (`dynamodb:DeleteTable`, `kms:ScheduleKeyDeletion`, `logs:DeleteLogGroup`, `cloudformation:DeleteStack`) and create roles. | Fixed by D4: read, Lambda code and configuration, and state only, with no deletes but the role's own lock file. |
| S2 | Medium | A CD role that can write `greeter-http/shared.tfstate` could tamper with the state of the root that defines its own permissions. | D4 scopes each role's state access to its own environment's key only. |
| S3 | Medium | `iam:PassRole` on a wildcard would let CD give any role to a new function. | T5: each role passes only its own environment's function role, only to `lambda.amazonaws.com`, enforced by a variable validation that runs at plan time. |
| S4 | Low | Variable validations on the policy file run at plan time. A policy edited after the plan would not be checked. | The saved plan is what is applied, and the plan holds the policy content. |
| S5 | Info | The trust subjects stay the immutable, environment-bound subjects. GitHub environment protection rules still guard the CD roles. | Kept. The tests compare them with the decided subjects. |
| S6 | Medium | One CD role served both environments, so a token for the `stage` environment could update the prod function and write the prod state. Prod's required reviewers protect only jobs that use `environment: prod`, not the role. | Decided by the user and fixed in this change: one CD role per environment. `greeter-http-cd-deploy` becomes the prod role, trusted only for `:environment:prod`; `greeter-http-cd-stage` is created, trusted only for `:environment:stage`; each policy names only its environment's resources and state (D2, D4). |
| S7 | Medium | `iam:PassRole` together with `lambda:UpdateFunctionConfiguration` let CD attach any of the four roles to either function. CD never updates the canary, so passing a canary role is never needed. | Decided by the user and fixed in this change: each role's `iam:PassRole` names exactly its own environment's function role, with `iam:PassedToService` `lambda.amazonaws.com`, and no canary role (D4, T5). Change 2's release-mode gate fails on a change to the function's `role` (Open Questions). |
| S8 | Low | `kms:CreateGrant` through Lambda can still create a grant with any operations for any grantee. | Fixed: `KmsGrantForLambda` holds `kms:CreateGrant` alone, with `Bool` `kms:GrantIsForAWSResource` `true` (task 3.1), checked by task 1.5. |
| S9 | Low | The policy file variables are paths. A `-var` override could point one at any file on disk. | Fixed: a validation requires the path to start with `policies/` or `tests/fixtures/` and contain no `..` (task 2.1). |
| S10 | Medium | Planning the service root while assuming a CD role cannot run from a workstation, because each CD role trusts only GitHub OIDC subjects. | Fixed in the runbook: D8 step 6 uses `aws iam simulate-principal-policy` on both roles (task 5.1). The user runs it; it is read-only. |
| S11 | Medium | Anyone who can run a workflow job with `environment: stage` or `environment: prod` gets that environment's CD role. Nothing in the repo checks that those GitHub environments allow only main and release tags. | Fixed in the runbook: D8 step 1 checks both environments' deployment branch policies and stops unless they allow only `main` and `v*` tags (task 5.1). That call reaches GitHub, not AWS. |
| S12 | Low | `infra/terraform/shared/policies/` decides what CD can do, and the repo has no CODEOWNERS file, so a change to it needs no specific reviewer. | Accepted by the user, no task: this is a single-maintainer organisation, so CODEOWNERS adds no independent reviewer, because an author can't approve their own PR. Revisit when a second maintainer joins. |
| S13 | Info | Each CD role can write its environment's state, so it could rewrite state to hide or orphan a resource. | Accepted: a deploy needs state write. The bucket's versioning (checked by the runbook, adopt-terraform S9) allows recovery, and S2 keeps CD off the shared state and the other environment's state. |
| S14 | Info | `kms:Decrypt` through Lambda and `lambda:GetFunction` let CD read the function's environment variables and download its code. | Accepted: the variables hold no secret, and the code is already public in the release. |

Checklist items with no finding:
- **The HTTP handler:** this change does not touch it, so OWASP API Top 10, input reflection, error leakage and log injection do not apply.
- **Telemetry:** no signal changes.
- **greeter-core:** the `Gemfile` and lockfile do not change.
- **Event payloads:** no workflow takes a new payload.
- **Synthetic traffic:** no new tool sends traffic.
- **Tokens and secrets:** no new token or secret. The CI job's tflint step reuses the read-only `github.token` (task 4.3).
- **Action pins:** pinned by SHA, checked by `bin/check-action-pins`.
- **The shared plan gate (D5):** it reuses the rule that no plan value is printed.

## Risks / Trade-offs

- The earlier risk about subject order is removed. Each CD role now has one
  subject, so the module writes `sub` as a string and there is no order the
  provider could compare.
- [The D4 read list misses an action the provider calls] → D8 step 6 shows it
  before CD depends on the policy, and change 2's first CD plan proves it. The
  fix is a reviewed change to the policy file.
- [After the apply, `sam deploy` stops working, and `greeter-http-cd-deploy`
  no longer accepts a stage token] → CD is already disabled until change 2
  merges, and change 2 points the stage job at `greeter-http-cd-stage`.
- [The policies hold exact ARNs with generated suffixes] → They come from the
  inventories, and `cd_deploy_policy_spec.rb` fails if they drift from them.

The state bucket uses SSE-S3 (AES256, set in Card 7 Part 2), so no KMS
permission for state is needed.

## Migration Plan

D8, written into `docs/runbooks/adopt-terraform.md`. Rollback: the old policy
and trust are in git history and in `shared.json`. The user can put them back
with `aws iam put-role-policy` and `aws iam update-assume-role-policy`, delete
`greeter-http-cd-stage`, and remove the shared state.

## Open Questions

- **Deletion protection in change 2:** decided. The user applies the one-time
  `deletion_protection_enabled` update from main in change 2; no CD role gets
  `dynamodb:UpdateTable`.
- **Change 2's release-mode gate:** it must fail on a change to the function's
  `role`, because with S7 each CD role can pass only its own function role, and
  a release never changes it. Recorded for change 2; no task here.
