# shared-iam-roles Specification

## Purpose
Defines the Terraform root that owns the GitHub OIDC roles of greeter-http: one
CD role per environment, the SLO report role, how the live roles are adopted,
and each CD role's Terraform deploy policy, which grants what a deploy of its
own environment needs and no more.

## Requirements

### Requirement: The shared root adopts the GitHub OIDC roles by import

`infra/terraform/shared` SHALL compose the `github-oidc-role` module at the
v0.2.0 commit, set once as the local `module_ref`, for
`greeter-http-cd-deploy` (the prod CD role), a new `greeter-http-cd-stage`,
`greeter-http-slo-report`, a new `greeter-http-drift` and a new
`greeter-http-plan`, keep its state at key `greeter-http/shared.tfstate`, and
adopt the two live roles and their inline policies with one import block each.
Each CD role SHALL trust exactly one subject, its own environment's.

#### Scenario: All three roles use the pinned module

- **WHEN** the shared root's `.tf` files are read
- **THEN** there are exactly five module blocks, `cd_prod_role`, `cd_stage_role`, `slo_report_role`, `drift_role` and `plan_role`, each with source `git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}` and no other `ref`, with, comments ignored, exactly one assignment of `module_ref`, in a `locals` block, whose value is the string literal `6377b585b18405b632073899bdedde424a66c958`, and Terraform and the aws provider have the same constraints as `infra/terraform/greeter-http`

#### Scenario: The shared state has its own key

- **WHEN** the shared root's backend block and `backend/shared.hcl` are read
- **THEN** the backend block sets no argument, and the file sets bucket `greeterhq-tfstate-757721680185-eu-west-2`, key `greeter-http/shared.tfstate`, region `eu-west-2`, `encrypt = true`, `use_lockfile = true` and no `dynamodb_table`

#### Scenario: Four import blocks hold the live ids

- **WHEN** the shared root's import blocks are resolved with `shared.tfvars`
- **THEN** their targets are exactly the role and the inline policy of `cd_prod_role` and of `slo_report_role`, each once, `cd_stage_role` and `drift_role` have none, every id is built only from variables, and the ids equal the role names and `<role>:<policy>` names in `infra/terraform/inventory/shared.json`

#### Scenario: Role settings and trust match the decided roles

- **WHEN** `shared.tfvars` is planned under the mock provider
- **THEN** the prod CD role and the SLO role have the name, path, description, maximum session duration and inline policy name in `shared.json`, the stage CD role is `greeter-http-cd-stage` with path `/`, 3600 seconds and policy `greeter-http-cd-stage`, the drift role is `greeter-http-drift` with path `/`, 3600 seconds and policy `greeter-http-drift`, all four use the live OIDC provider ARN, and the subjects are exactly `[<prefix>:environment:prod]`, `[<prefix>:environment:stage]`, the live SLO subject and `[<prefix>:ref:refs/heads/main]` for the drift role, where `<prefix>` is `repo:greeterhq@343557488/greeter-http@1411751625`

#### Scenario: The adoption plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan that imports the four live resources, creates the stage CD role and its inline policy, and updates only the prod CD role's `assume_role_policy` and its inline policy's `policy`
- **THEN** it prints `plan-check: import 4, add 2, change 2, destroy 0` and exits 0

#### Scenario: The drift role plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan whose only changes create `module.drift_role.aws_iam_role.this` and `module.drift_role.aws_iam_role_policy.this`, with no import
- **THEN** it prints `plan-check: import 0, add 2, change 0, destroy 0` and exits 0

#### Scenario: The plan role plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan whose only changes create `module.plan_role.aws_iam_role.this` and `module.plan_role.aws_iam_role_policy.this`, with no import
- **THEN** it prints `plan-check: import 0, add 2, change 0, destroy 0` and exits 0

#### Scenario: A malformed plan role plan fails the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan that creates only one of `module.plan_role.aws_iam_role.this` and `module.plan_role.aws_iam_role_policy.this`, or creates both together with `module.drift_role`'s creates or with any other resource, or updates, deletes or replaces any resource alongside them, or imports any resource alongside them
- **THEN** it exits 1, prints `<address>: create missing` for the plan role resource the plan does not create, and names each resource outside the plan role plan's shape with its address and its action or attributes

#### Scenario: Any other change fails the shared gate

- **WHEN** the plan is neither the adoption plan nor the drift role plan: it also changes the SLO role or its policy, changes another attribute of the prod CD role, updates any resource alongside the drift role's creates, creates any other resource, imports any resource alongside the drift role's creates, deletes or replaces a resource, or imports fewer than the four live resources in an adoption plan
- **THEN** it exits 1 and names each resource address with its action or attributes

### Requirement: Each CD role's policy allows a Terraform deploy of its own environment and nothing more

`infra/terraform/shared/policies/cd-deploy-prod.json` and `cd-deploy-stage.json`
SHALL each allow a Terraform deploy of `infra/terraform/greeter-http` in one
environment: reading its resources, updating its Lambda code and configuration,
tagging, writing its canary role's inline policy, and its own state object and
lock file.
`Resource "*"` SHALL be used only for actions with no resource scope (T4),
`iam:PassRole` only for its own function role (T5), and no delete action but
its lock file.

#### Scenario: Every root resource can be read

- **WHEN** each CD policy is compared with its environment's inventory
- **THEN** every resource the service root manages in that environment is covered by the read actions its type needs, with `cloudwatch:DescribeAlarms` for the alarms coming only from the statement `CloudWatchDescribeAlarms`, and every statement names only ARNs of that environment's resources, except the T4 statement, `TagApi`, whose ARNs are `arn:aws:apigateway:eu-west-2::/tags/` followed by the environment's API ARN or its `$default` stage ARN, and `CloudWatchDescribeAlarms`, which holds exactly the action `cloudwatch:DescribeAlarms` and exactly the resource `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, and is the only such statement in each policy

#### Scenario: Lambda updates are limited to its own function

- **WHEN** each CD policy is read
- **THEN** `lambda:UpdateFunctionCode` and `lambda:UpdateFunctionConfiguration` appear only with exactly its environment's function ARN, and the only other write actions are `iam:PassRole` (T5), `iam:PutRolePolicy` in `PutCanaryRolePolicy`, its state object actions, the nine tag actions of `TagOwnResources`, `apigateway:PATCH` in `TagApiPatch`, `apigateway:POST` in `TagApi`, and, on exactly its environment's KMS key ARN with the condition `kms:ViaService` `lambda.eu-west-2.amazonaws.com`, `kms:Encrypt` in one statement and `kms:CreateGrant` alone in another that also has `Bool` `kms:GrantIsForAWSResource` `true`

#### Scenario: State access is limited to the service state

- **WHEN** each CD policy is read
- **THEN** `s3:GetObject` and `s3:PutObject` cover only `greeter-http/<env>.tfstate` and `greeter-http/<env>.tfstate.tflock` of its environment, `s3:DeleteObject` covers only that `.tflock` file, `s3:ListBucket` covers only the state bucket, with an `s3:prefix` condition on that state key, and its environment's canary bucket, and no statement covers `greeter-http/shared.tfstate` or the other environment's state

#### Scenario: Resource star is limited to unscopable actions (T4)

- **WHEN** the shared root is planned with both CD policy files
- **THEN** the plan succeeds, and every statement whose `Resource` is exactly `"*"` holds only actions in the T4 list of design.md

#### Scenario: A scopable action on Resource star fails the plan (T4)

- **WHEN** the shared root is planned with a CD policy that allows `lambda:UpdateFunctionCode` on `*`
- **THEN** the plan fails on that policy variable's T4 validation

#### Scenario: PassRole is limited to its own function role (T5)

- **WHEN** the shared root is planned with both CD policy files
- **THEN** in each, `iam:PassRole` appears only with exactly its own environment's function role ARN, only with the condition `StringEquals` `iam:PassedToService` `lambda.amazonaws.com`, and never with a canary role

#### Scenario: The function role variables match the inventories

- **WHEN** `shared.tfvars` is read
- **THEN** `cd_prod_function_role_arn` equals the function role ARN in `infra/terraform/inventory/greeter-http-prod.json`, and `cd_stage_function_role_arn` equals the function role ARN in `infra/terraform/inventory/greeter-http-stage.json`

#### Scenario: A broad or unconditioned PassRole fails the plan (T5)

- **WHEN** the shared root is planned with a CD policy that allows `iam:PassRole` on `role/greeter-http-*`, on the other environment's function role, on a canary role, or on its own function role without the `iam:PassedToService` condition
- **THEN** the plan fails on that policy variable's T5 validation

#### Scenario: No delete, create or wildcard action is allowed

- **WHEN** each CD policy is read
- **THEN** no action contains `*`, and no action's name starts with `Create`, `Delete`, `Remove`, `Detach`, `Put`, `Schedule` or `Disable`, except `s3:PutObject` and `s3:DeleteObject` as the state scenario allows, `kms:CreateGrant` as the Lambda scenario allows and `iam:PutRolePolicy` only as the scenario "Role policy writes are limited to its own canary role" allows, and no statement uses `NotAction` or `NotResource`

#### Scenario: Role policy writes are limited to its own canary role

- **WHEN** each CD policy is read
- **THEN** it has exactly one statement `PutCanaryRolePolicy`, with Effect `Allow`, exactly the action `iam:PutRolePolicy`, exactly one resource, its own environment's canary role ARN (`canary.ExecutionRoleArn` in that environment's inventory), and no `Condition`; no other statement names `iam:PutRolePolicy`; and the only other IAM write actions in the policy are `iam:PassRole` and `iam:TagRole`

### Requirement: The drift role can only read both environments' resources and service state

`policies/drift.json` in `infra/terraform/shared` SHALL allow only reads: the
read actions of both CD policies on both environments' resources,
`cloudwatch:DescribeAlarms` on `alarm:*` as the CD policies have it, and
`s3:GetObject` on only `greeter-http/stage.tfstate` and
`greeter-http/prod.tfstate`. It SHALL hold no write or delete action, no lock
file, no `iam:PassRole` and no `greeter-http/shared.tfstate`. Its ARN SHALL be
the output `drift_role_arn`.

#### Scenario: Every resource of both environments can be read

- **WHEN** `policies/drift.json` is compared with both environments' inventories
- **THEN** every resource the service root manages in stage and in prod is covered by the read actions its type needs in the CD policies, with the same resources, and `dynamodb:DescribeTable` is allowed on both tables

#### Scenario: The drift policy has exactly the decided statements

- **WHEN** `policies/drift.json` is parsed
- **THEN** its Sids are exactly `StateList`, `StateObjects`, `LambdaRead`, `LambdaLayer`, `IamRead`, `KmsRead`, `KmsDecryptForLambda`, `DynamoDbRead`, `LogsRead`, `LogsDescribe`, `ApiRead`, `SnsRead`, `CloudWatchAlarms`, `CloudWatchDescribeAlarms`, `CloudWatchSloDashboard`, `CanaryBucketRead` and `CanaryRead`, every statement has Effect `Allow`, and `CloudWatchDescribeAlarms` is exactly the statement of the same Sid in `cd-deploy-stage.json` and `cd-deploy-prod.json`

#### Scenario: State access is read-only and limited to the service state

- **WHEN** `policies/drift.json` is read
- **THEN** `s3:GetObject` covers exactly `greeter-http/stage.tfstate` and `greeter-http/prod.tfstate` in the state bucket, `s3:ListBucket` covers the state bucket only with an `s3:prefix` condition on those two keys and the two canary buckets, and no statement names a `.tflock` file or `greeter-http/shared.tfstate`

#### Scenario: The drift policy holds no write

- **WHEN** `policies/drift.json` is read
- **THEN** every action's name starts with `Get`, `List` or `Describe`, or is `apigateway:GET` or `kms:Decrypt`, `kms:Decrypt` appears only on the two environments' KMS key ARNs with `StringEquals` `kms:ViaService` `lambda.eu-west-2.amazonaws.com`, no action contains `*`, and no statement uses `NotAction` or `NotResource`

#### Scenario: A write in the drift policy fails the plan

- **WHEN** the shared root is planned with a drift policy that allows `iam:PassRole`, `s3:PutObject` or `lambda:UpdateFunctionCode`
- **THEN** the plan fails on the `drift_policy_file` variable's validation

#### Scenario: The drift role's ARN is an output

- **WHEN** the shared root's outputs are read
- **THEN** `drift_role_arn` is `module.drift_role.role_arn`

### Requirement: The plan role reads like the drift role and trusts only pull requests of this repository

The shared root SHALL create `greeter-http-plan` from the `github-oidc-role`
module (`module "plan_role"`) with exactly one subject,
`repo:greeterhq@343557488/greeter-http@1411751625:pull_request`, and SHALL
give it the inline policy of `policies/drift.json`, read through
`var.drift_policy_file`, with no second copy of that policy. No other role
SHALL trust a `pull_request` subject. The role's ARN SHALL be the output
`plan_role_arn`.

#### Scenario: The plan role has the decided settings and subject

- **WHEN** `shared.tfvars` is planned under the mock provider
- **THEN** `plan_role_name` is `greeter-http-plan`, `plan_description` is `Read-only plan on pull request for greeterhq/greeter-http`, `plan_policy_name` is `greeter-http-plan`, `plan_subjects` is exactly `["repo:greeterhq@343557488/greeter-http@1411751625:pull_request"]`, and the root's one `oidc_provider_arn` is the live OIDC provider ARN that every role uses

#### Scenario: The plan role uses the drift policy file and no copy

- **WHEN** `main.tf`, `variables.tf` and the files in `policies/` are read
- **THEN** `module.plan_role` sets `policy_json = file("${path.module}/${var.drift_policy_file}")`, no variable named `plan_policy_file` exists, and `policies/` holds exactly the five files `cd-deploy-prod.json`, `cd-deploy-stage.json`, `drift.json`, `slo-report.json` and `README.md`

#### Scenario: Only the plan role trusts a pull request subject

- **WHEN** the subjects of every role in `shared.tfvars` are read
- **THEN** `plan_subjects` is the only list with a subject that ends in `:pull_request`, no subject of any role contains `*`, and every subject of the other four roles ends in `:environment:prod`, `:environment:stage` or `:ref:refs/heads/main`

#### Scenario: The plan role ARN is an output

- **WHEN** the shared root's outputs are read
- **THEN** `plan_role_arn` is `module.plan_role.role_arn`, and its description tells the user to set it as the repository variable `AWS_PLAN_ROLE_ARN`

### Requirement: Each CD role can tag only its own environment's resources with Service and Environment

Each CD policy SHALL allow tag writes only through `TagOwnResources` (nine
`TagResource` and `TagRole` actions on the environment's 19 taggable resources),
`TagApiPatch` (`apigateway:PATCH`) and `TagApi` (`apigateway:POST`), each with
both tag key conditions. It SHALL allow no untag action, no
`s3:PutBucketTagging` and no `apigateway:*` action, and stay below 10,240
characters without whitespace.

#### Scenario: Every taggable resource of the environment can be tagged

- **WHEN** each CD policy is compared with its environment's inventory
- **THEN** `TagOwnResources` has Effect `Allow`, exactly the actions `lambda:TagResource`, `iam:TagRole`, `kms:TagResource`, `dynamodb:TagResource`, `logs:TagResource`, `sns:TagResource`, `cloudwatch:TagResource`, `synthetics:TagResource` and `s3:TagResource`, and exactly the 19 ARNs of its environment's function, two IAM roles, KMS key, table, two log groups (without `:*`), topic, nine alarms, canary bucket (without `/*`) and canary, with no wildcard and no ARN of the other environment; `TagApiPatch` has exactly the action `apigateway:PATCH` on exactly the environment's API ARN and its `$default` stage ARN; and `TagApi` has exactly the action `apigateway:POST` on exactly `arn:aws:apigateway:eu-west-2::/tags/` followed by each of those two ARNs as they are, and not in URL-encoded form

#### Scenario: Tag writes are limited to the two tag keys

- **WHEN** each CD policy is parsed
- **THEN** each of `TagOwnResources`, `TagApiPatch` and `TagApi` has exactly the condition `ForAllValues:StringEquals` `aws:TagKeys` `["Service", "Environment"]` and the condition `Null` `aws:TagKeys` `false`, and no other condition, and no other statement allows a tag action or `apigateway:PATCH` or `apigateway:POST`

#### Scenario: No untag action and no s3:PutBucketTagging

- **WHEN** each CD policy is read
- **THEN** no action's name starts with `Untag`, `s3:PutBucketTagging` is not allowed, and the only `apigateway:` actions are `apigateway:GET`, `apigateway:PATCH` and `apigateway:POST`

#### Scenario: Each policy stays under the IAM size limit

- **WHEN** each CD policy file is read
- **THEN** it has fewer than 10,240 characters once all whitespace is removed
