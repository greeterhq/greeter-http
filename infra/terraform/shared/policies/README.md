# Policies of the GitHub OIDC roles

The inline policies of the five roles that the shared root
`infra/terraform/shared` manages. Terraform attaches each file with the
`github-oidc-role` module (greeter-infra-modules v0.2.0); nobody attaches them
by hand. The trust policies are not files: the module builds each one from the
role's subjects in `shared.tfvars`, with `StringEquals` on the subject and the
`sts.amazonaws.com` audience.

| File | Role | Trusted subject |
|---|---|---|
| `cd-deploy-prod.json` | `greeter-http-cd-deploy` (prod CD) | `...:environment:prod` |
| `cd-deploy-stage.json` | `greeter-http-cd-stage` (stage CD) | `...:environment:stage` |
| `drift.json` | `greeter-http-drift` (read-only drift detection) | `...:ref:refs/heads/main` |
| `drift.json` | `greeter-http-plan` (read-only plan on pull request) | `...:pull_request` |
| `slo-report.json` | `greeter-http-slo-report` | `...:ref:refs/heads/main` |

Every subject starts with the immutable prefix
`repo:greeterhq@343557488/greeter-http@1411751625` (this repository has
`use_immutable_subject: true`).

The files are pure IAM policy documents, with no comments, because IAM rejects
any top-level key other than `Version`, `Id` and `Statement`. The rationale is
here. The design is in `openspec/changes/adopt-shared-roles/design.md` (D4)
until that change is archived.

## The CD deploy policies

Each CD role can run a Terraform deploy of `infra/terraform/greeter-http` in its
own environment and nothing more: read and refresh every resource of that
environment, update its Lambda function's code and configuration, write the
tags `Service` and `Environment` on its own environment's resources, write the
inline policy of its own canary role, and read and write its own state. It
cannot create or delete any resource. Apart from the function's code and
configuration, the tags and the canary role's inline policy, it changes no
attribute of any resource. Every other change to the alarms, the dashboard, the
canary, the table and the other resources is made by the user from main. The
role cannot remove a tag either (no untag action): the user does that from
main.

**Residual risk of `PutCanaryRolePolicy`.** `iam:PutRolePolicy` has no condition
key for the policy name, so the permission cannot be limited to one policy. A
CD role could replace `canary-permissions` or add a second inline policy to its
canary role. The nightly drift run shows a changed `canary-permissions`. It does
not show a second inline policy: the module manages only `canary-permissions`
with `aws_iam_role_policy` and has no exclusive resource. CloudTrail shows both
as `PutRolePolicy` on the canary role. A CD role cannot run anything as the
canary role: it has no `iam:PassRole` for it, no `sts:AssumeRole`, no
`iam:UpdateAssumeRolePolicy`, no write on the canary or its bucket, and its
Lambda permissions apply to its own function only. This risk is accepted. A
permissions boundary on the canary role, or an exclusive inline policy resource
in the module, would limit it further. Both are possible later changes (change
`canary-role-policy-permission`, design.md S1 and S5).

One role per environment means a token for the `stage` environment can reach
no prod resource, with one read-only exception: `CloudWatchDescribeAlarms`
lets each role describe every alarm in the account, the other environment's
included (see below). Apart from that statement and `LogsDescribe`, no
statement in `cd-deploy-stage.json` names a prod ARN, and the other way round.
Every named ARN comes from `infra/terraform/inventory/greeter-http-<env>.json`.

| Sid | Why |
|---|---|
| `StateRead` | `s3:ListBucket` on the state bucket, only for keys under `greeter-http/<env>.tfstate`. |
| `StateObjects` | Read and write the environment's state object and its `.tflock` file. |
| `StateLocks` | `s3:DeleteObject` on the `.tflock` file only: S3 locking deletes it to release the lock. It is the only delete in the policy. |
| `LambdaRead` | The reads a refresh of the function makes. |
| `LambdaDeploy` | `UpdateFunctionCode` and `UpdateFunctionConfiguration` on the environment's function only. |
| `LambdaLayer` | Read the ADOT collector layer version the function uses. |
| `PassFunctionRole` | `iam:PassRole` on the environment's function role only, with `iam:PassedToService` `lambda.amazonaws.com` (T5). No canary role: CD cannot pass the canary role to a service and never updates the canary. It may write the canary role's inline policy (`PutCanaryRolePolicy`), which is not a pass. |
| `IamRead` | Refresh the function role and the canary role. |
| `PutCanaryRolePolicy` | `iam:PutRolePolicy` on the environment's canary role only (`canary.ExecutionRoleArn` in its inventory). It lets a module update of the canary's inline policy apply in place, as greeter-infra-modules v0.2.0 does for `cloudwatch:PutMetricData`. It has no condition, because the action has no condition key for the policy name. It is the only IAM write besides `iam:PassRole` and `iam:TagRole`, and no other statement may name it. See the residual risk above (change `canary-role-policy-permission`). |
| `KmsRead` | Refresh the environment's KMS key. |
| `KmsForLambda` | `kms:Decrypt` and `kms:Encrypt` on the key, only through Lambda (`kms:ViaService`). Lambda calls them as the caller to wrap and read the CMK-encrypted environment variables. |
| `KmsGrantForLambda` | `kms:CreateGrant` on the key, only through Lambda and only for AWS resources (`kms:GrantIsForAWSResource`). It is a separate statement because that condition key is present only on grant requests, so it would deny `Encrypt` and `Decrypt` on a shared statement. |
| `DynamoDbRead` | Refresh the table. |
| `LogsRead` | Read the tags of the two log groups. |
| `LogsDescribe` | `logs:DescribeLogGroups` on `*`: the action has no resource-level scope (T4). It is the only `Resource "*"` statement. |
| `ApiRead` | `apigateway:GET` on the environment's HTTP API and its sub-resources. |
| `SnsRead` | Refresh the paging topic. |
| `CloudWatchAlarms` | `cloudwatch:ListTagsForResource`: the tags of the environment's nine alarms. |
| `CloudWatchDescribeAlarms` | `cloudwatch:DescribeAlarms` on `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, and nothing else. The refresh of a composite alarm is authorized against `alarm:*`: CloudTrail recorded the AccessDenied of the first Terraform CD run (v0.5.33) on that resource although all nine alarm ARNs were allowed, so no narrower resource works. The action is read-only. Besides the T4 statement, it is the only statement whose resource reaches beyond the environment; no other action gets a wildcard resource for it (change `read-composite-alarms`, design.md R1). |
| `CloudWatchSloDashboard` | Read the environment's SLO dashboard. |
| `CanaryBucketRead` | `s3:ListBucket` (the provider's existence check) and the bucket reads of the canary artifacts bucket, each named. |
| `CanaryRead` | Refresh the canary. |
| `TagOwnResources` | The nine tag actions `lambda:TagResource`, `iam:TagRole`, `kms:TagResource`, `dynamodb:TagResource`, `logs:TagResource`, `sns:TagResource`, `cloudwatch:TagResource`, `synthetics:TagResource` and `s3:TagResource`, on the 19 ARNs of the environment's taggable resources: the function, its two IAM roles, the KMS key, the table, the two log groups (without `:*`), the topic, the nine alarms, the canary bucket (without `/*`) and the canary. Conditions: `ForAllValues:StringEquals` on `aws:TagKeys` with exactly `Service` and `Environment`, and `Null` on `aws:TagKeys` with the string `"false"`. No wildcard, no untag action and no `s3:PutBucketTagging`, which replaces all tags and has no tag key condition. The dashboard, layer, inline policies, integration, route, Lambda permission and bucket sub-resources take no tags, so they get no permission (change `tag-permissions`, design.md D1 and D6). |
| `TagApiPatch` | `apigateway:PATCH` on the environment's API ARN and its `$default` stage ARN, with the same two conditions as `TagOwnResources`. A tag request on an HTTP API needs `apigateway:PATCH` on the API or stage as well as `apigateway:POST` on its `/tags/` ARN. The `Null` condition is what keeps this statement to tagging: `ForAllValues:StringEquals` is also true for a request that has no tag keys, so without `Null` the same action would also allow `UpdateApi` and `UpdateStage`, which change the API settings (design.md D4 and S2). |
| `TagApi` | `apigateway:POST` on `arn:aws:apigateway:eu-west-2::/tags/` followed by the API ARN and by the `$default` stage ARN, each as it is and not URL-encoded, with the same two conditions. The permission test passed with this form and denied the URL-encoded one (design.md D3). |

The state bucket uses SSE-S3 (AES256), so no KMS permission is needed for
state.

The root's variable validations check both files on every plan:
- the path starts with `policies/` or `tests/fixtures/` and has no `..`;
- T4: a statement whose `Resource` is exactly `"*"` holds only
  `logs:DescribeLogGroups`;
- T5: `iam:PassRole` names exactly the environment's function role, with
  `iam:PassedToService` `lambda.amazonaws.com`;
- no action contains `*`, and no statement uses `NotAction` or `NotResource`.

`spec/infra/cd_deploy_policy_spec.rb` checks every ARN against the inventories,
and `spec/infra/slo_iam_spec.rb` checks the CloudWatch statements.

### If a deploy fails with AccessDenied

The read list was derived from the resources the service root manages, and
checked with `aws iam simulate-principal-policy`
(`docs/runbooks/adopt-terraform.md`). The simulator is not evidence for every
action: it reported `allowed` for `cloudwatch:DescribeAlarms` on the composite
alarms while the real call was denied. CloudTrail is the evidence: find the
denied event and read the resource it was evaluated on.

If a CD plan fails with `AccessDenied` on a read action, add that action,
scoped to the exact ARN, to the statement of its service in both files, unless
CloudTrail shows the denial on a wildcard resource. Only then give the action a
statement of its own on exactly that wildcard resource, as
`CloudWatchDescribeAlarms` does, and record why. Then apply the shared root
from main.

## The drift policy

`greeter-http-drift` is the read-only role that the nightly
`.github/workflows/drift.yml` workflow assumes to plan stage and prod with
`-lock=false -detailed-exitcode` (change `detect-drift`, design.md D1 to D3).
Set the repository variable `AWS_DRIFT_ROLE_ARN` to the shared root's
`drift_role_arn` output.

It reads what a CD plan reads, in both environments, and nothing else: every
read statement of `cd-deploy-stage.json` and `cd-deploy-prod.json`, each with
both environments' ARNs, and the two service state objects.
`spec/infra/drift_policy_spec.rb` derives the expected reads from the same
inventories as the CD policy spec, so the two cannot disagree.

| Sid | Why |
|---|---|
| `StateList` | `s3:ListBucket` on the state bucket, only for keys under `greeter-http/stage.tfstate` and `greeter-http/prod.tfstate`. |
| `StateObjects` | `s3:GetObject` on the two service state objects. No `PutObject`, no lock file. |
| `LambdaRead` | The reads a refresh of each function makes. |
| `LambdaLayer` | Read the ADOT collector layer version both functions use. |
| `IamRead` | Refresh both function roles and both canary roles. |
| `KmsRead` | Refresh both KMS keys. |
| `KmsDecryptForLambda` | `kms:Decrypt` on both keys, only through Lambda (`kms:ViaService`): the function's refresh reads its CMK-encrypted environment variables as the caller. No `Encrypt` and no `CreateGrant`. |
| `DynamoDbRead` | Refresh both tables. `dynamodb:DescribeTable` is also the workflow's deletion protection check. |
| `LogsRead` | Read the tags of the four log groups. |
| `LogsDescribe` | `logs:DescribeLogGroups` on `*` (T4), as in the CD policies. |
| `ApiRead` | `apigateway:GET` on both HTTP APIs and their sub-resources. |
| `SnsRead` | Refresh both paging topics. |
| `CloudWatchAlarms` | `cloudwatch:ListTagsForResource` on the 18 alarms. |
| `CloudWatchDescribeAlarms` | Exactly the statement of the CD policies: `cloudwatch:DescribeAlarms` on `alarm:*`, where CloudTrail records the composite alarms' refresh. |
| `CloudWatchSloDashboard` | Read both SLO dashboards. |
| `CanaryBucketRead` | The bucket reads of both canary artifacts buckets. |
| `CanaryRead` | Refresh both canaries. |

- **Trust.** The only subject is this repository's main branch, the same as
  the SLO report role's, so the workflow uses no GitHub environment. The
  condition fixes the branch, not the workflow: any workflow on `main` with
  `id-token: write` could assume the role (detect-drift design.md S1). That is
  accepted because the role only reads, and branch protection on `main`
  guards which workflows exist there.
- **No lock file.** The plan runs with `-lock=false`. An S3 lock is written
  with `PutObject`, which the role does not have, so a drift run can never hold
  or break a lock that CD or the user needs.
- **No shared state.** No statement names `greeter-http/shared.tfstate`: the
  drift role cannot read the roles' own state.
- **Checks.** The root's validations of `drift_policy_file` fail a plan whose
  drift policy holds anything but `Get`, `List` and `Describe` actions,
  `apigateway:GET` and `kms:Decrypt`, a wildcard action, `NotAction`,
  `NotResource`, or `Resource "*"` outside the T4 list.

## The plan role

`greeter-http-plan` is the read-only role that `.github/workflows/plan.yml`
assumes to plan stage and prod for a pull request, with `-lock=false` (change
`plan-on-pull-request`, design.md D1 and D2). Set the repository variable
`AWS_PLAN_ROLE_ARN` to the shared root's `plan_role_arn` output.

- **Policy.** It has no file of its own: `module.plan_role` reads `drift.json`
  through `var.drift_policy_file`. A plan needs exactly the reads a drift plan
  needs, and a copy would drift from the original. **A change to `drift.json`
  is a change to both roles**, so the drift policy validations and
  `spec/infra/drift_policy_spec.rb` guard both.
- **Trust.** The only subject is this repository's `pull_request` subject,
  `repo:greeterhq@343557488/greeter-http@1411751625:pull_request`. No other
  role trusts it. The condition fixes the event and the repository, not the
  workflow or the pull request: any workflow of a pull request from this
  repository with `id-token: write` can assume the role, including one the pull
  request changes. A fork's pull request gets no OIDC token. Anyone with write
  access to the repository can therefore read both environments' service state
  through this role, so keep write access small and keep secrets out of state.
- **No lock file, no shared state.** As for the drift role: the plan runs with
  `-lock=false`, and the role cannot read `greeter-http/shared.tfstate`.

## The SLO report role

`greeter-http-slo-report` is the read-only role that the weekly
`.github/workflows/slo-report.yml` workflow assumes to run `bin/slo-report`.
Set the repository variables `AWS_SLO_REPORT_ROLE_ARN`
(`arn:aws:iam::757721680185:role/greeter-http-slo-report`) and `PROD_API_ID`.

- **Trust.** The only subject is this repository's main branch. The workflow
  uses no GitHub environment, because an environment changes the subject. The
  condition fixes the branch, not the workflow, so any workflow on `main` with
  `id-token: write` can assume the role; branch protection on `main` guards
  that. A failing run with "Not authorized to perform
  sts:AssumeRoleWithWebIdentity" means the subject GitHub sends differs from
  `slo_report_subjects` in `shared.tfvars`.
- **Permissions.** One action, `cloudwatch:GetMetricData`, on `*`. The action
  supports no resource-level permission and no condition key that narrows the
  namespace, so `*` is the narrowest scope. It cannot read stack resources,
  which is why the workflow takes the API id from `PROD_API_ID`.
- **Session.** One hour at most.

`slo-report.json` equals the live policy, so its import changes nothing.

## How the policy files are checked

checkov does not read a policy that Terraform loads with `file()`. With checkov
3.4.14, a policy with Action `"*"` on Resource `"*"` loaded with `file()` in an
`aws_iam_role_policy` resource passed, and the same policy written inline with
`jsonencode` failed several IAM checks. Every policy file of this root reaches
its role through `file()` (`policy_json` in `main.tf`), and `bin/tf-check` runs
checkov on the root only, so do not count on checkov for these files. These
checks cover them instead:

| Check | What it covers |
|---|---|
| The variable validations of `cd_prod_policy_file` and `cd_stage_policy_file` in `variables.tf`, on every plan | The path starts with `policies/` or `tests/fixtures/` and has no `..`; T4 (`Resource "*"` only for `logs:DescribeLogGroups`); T5 (`iam:PassRole` on the environment's function role only, to Lambda); no wildcard action, no `NotAction`, no `NotResource`. |
| The variable validations of `drift_policy_file`, on every plan | The path rule, T4, no wildcard action, `NotAction` or `NotResource`, and only `Get`, `List` and `Describe` actions plus `apigateway:GET` and `kms:Decrypt`. The plan role reads the same file, so they cover both roles. |
| `spec/infra/cd_deploy_policy_spec.rb` | Every ARN of the two CD policies against the inventories, the state access, and no wildcard action, `NotAction` or `NotResource`. No action name starts with `Create`, `Delete`, `Remove`, `Detach`, `Put`, `Schedule` or `Disable`, except `s3:PutObject`, `s3:DeleteObject`, `kms:CreateGrant` and `iam:PutRolePolicy`. It also checks that `PutCanaryRolePolicy` occurs once, with Effect `Allow`, exactly `iam:PutRolePolicy`, exactly its own environment's canary role ARN and no `Condition`, that no other statement names `iam:PutRolePolicy` (also as `iam:Put*` or `iam:*`), and that no other statement holds an IAM write besides `iam:PassRole` and `iam:TagRole`. It also checks the three tag statements: their exact actions and ARNs, both conditions with only the two tag keys, no other statement that allows a tag action, `apigateway:PATCH` or `apigateway:POST`, no untag action, no `s3:PutBucketTagging`, and that each file has fewer than 10,240 characters without whitespace (the IAM limit of an inline role policy). |
| `spec/infra/drift_policy_spec.rb` | The drift policy's reads against both inventories, its exact statements, the read-only state access, and no write (`kms:Decrypt` only on both keys through Lambda). |
| `spec/infra/slo_iam_spec.rb` | The CloudWatch statements of the CD policies, which accept `cloudwatch:TagResource` only in `TagOwnResources`, and `slo-report.json` as exactly one statement, Allow `cloudwatch:GetMetricData` on `*`, equal to the live policy. |
| `spec/infra/plan_role_spec.rb` | The plan role takes its policy from `var.drift_policy_file`, and no copy exists. |
| `spec/infra/terraform_shared_tests_spec.rb` | Runs the files in `tests/` that make each validation fail on a bad fixture. It runs only with `GREETER_TERRAFORM_TESTS=1`, which the CI "Terraform" job sets. |

`slo_report_policy_file` has only the path rule. Its `Resource "*"` is outside
T4, and only `slo_iam_spec.rb` checks that file. None of these checks replaces a
review of a change to a policy file.
