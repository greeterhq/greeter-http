# Spec Delta

## MODIFIED Requirements

### Requirement: The shared root adopts the GitHub OIDC roles by import

`infra/terraform/shared` SHALL compose the `github-oidc-role` module at commit
`2ea83eaebbbd528d61875803761bb2b8db5983e8` for `greeter-http-cd-deploy` (the
prod CD role), a new `greeter-http-cd-stage`, `greeter-http-slo-report` and a
new `greeter-http-drift`, keep its state at key `greeter-http/shared.tfstate`,
and adopt the two live roles and their inline policies with one import block
each. Each CD role SHALL trust exactly one subject, its own environment's.

#### Scenario: All three roles use the pinned module

- **WHEN** the shared root's `.tf` files are read
- **THEN** there are exactly four module blocks, `cd_prod_role`, `cd_stage_role`, `slo_report_role` and `drift_role`, each with source `git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8`, and Terraform and the aws provider have the same constraints as `infra/terraform/greeter-http`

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

#### Scenario: Any other change fails the shared gate

- **WHEN** the plan is neither the adoption plan nor the drift role plan: it also changes the SLO role or its policy, changes another attribute of the prod CD role, updates any resource alongside the drift role's creates, creates any other resource, imports any resource alongside the drift role's creates, deletes or replaces a resource, or imports fewer than the four live resources in an adoption plan
- **THEN** it exits 1 and names each resource address with its action or attributes

## ADDED Requirements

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
