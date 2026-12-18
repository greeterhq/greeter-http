# shared-iam-roles Specification

## Purpose
Defines the Terraform root that owns the GitHub OIDC roles of greeter-http: one
CD role per environment, the SLO report role, how the live roles are adopted,
and each CD role's Terraform deploy policy, which grants what a deploy of its
own environment needs and no more.

## Requirements

### Requirement: The shared root adopts the GitHub OIDC roles by import

`infra/terraform/shared` SHALL compose the `github-oidc-role` module at commit
`2ea83eaebbbd528d61875803761bb2b8db5983e8` for `greeter-http-cd-deploy` (the
prod CD role), a new `greeter-http-cd-stage` and `greeter-http-slo-report`,
keep its state at key `greeter-http/shared.tfstate`, and adopt the two live
roles and their inline policies with one import block each. Each CD role SHALL
trust exactly one subject, its own environment's.

#### Scenario: All three roles use the pinned module

- **WHEN** the shared root's `.tf` files are read
- **THEN** there are exactly three module blocks, `cd_prod_role`, `cd_stage_role` and `slo_report_role`, each with source `git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8`, and Terraform and the aws provider have the same constraints as `infra/terraform/greeter-http`

#### Scenario: The shared state has its own key

- **WHEN** the shared root's backend block and `backend/shared.hcl` are read
- **THEN** the backend block sets no argument, and the file sets bucket `greeterhq-tfstate-757721680185-eu-west-2`, key `greeter-http/shared.tfstate`, region `eu-west-2`, `encrypt = true`, `use_lockfile = true` and no `dynamodb_table`

#### Scenario: Four import blocks hold the live ids

- **WHEN** the shared root's import blocks are resolved with `shared.tfvars`
- **THEN** their targets are exactly the role and the inline policy of `cd_prod_role` and of `slo_report_role`, each once, `cd_stage_role` has none, every id is built only from variables, and the ids equal the role names and `<role>:<policy>` names in `infra/terraform/inventory/shared.json`

#### Scenario: Role settings and trust match the decided roles

- **WHEN** `shared.tfvars` is planned under the mock provider
- **THEN** the prod CD role and the SLO role have the name, path, description, maximum session duration and inline policy name in `shared.json`, the stage CD role is `greeter-http-cd-stage` with path `/`, 3600 seconds and policy `greeter-http-cd-stage`, all three use the live OIDC provider ARN, and the subjects are exactly `[<prefix>:environment:prod]`, `[<prefix>:environment:stage]` and the live SLO subject, where `<prefix>` is `repo:greeterhq@343557488/greeter-http@1411751625`

#### Scenario: The adoption plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan that imports the four live resources, creates the stage CD role and its inline policy, and updates only the prod CD role's `assume_role_policy` and its inline policy's `policy`
- **THEN** it prints `plan-check: import 4, add 2, change 2, destroy 0` and exits 0

#### Scenario: Any other change fails the shared gate

- **WHEN** the plan also changes the SLO role or its policy, changes another attribute of the prod CD role, creates any other resource, deletes or replaces a resource, or imports fewer than the four live resources
- **THEN** it exits 1 and names each resource address with its action or attributes

### Requirement: Each CD role's policy allows a Terraform deploy of its own environment and nothing more

`policies/cd-deploy-prod.json` and `policies/cd-deploy-stage.json` in
`infra/terraform/shared` SHALL each allow a Terraform deploy of
`infra/terraform/greeter-http` in one environment: reading its resources,
updating its Lambda code and configuration, and its own state object and lock
file. `Resource "*"` SHALL be used only for actions with no resource scope (T4),
`iam:PassRole` only for its own function role with `iam:PassedToService` (T5),
and no delete action but its lock file.

#### Scenario: Every root resource can be read

- **WHEN** each CD policy is compared with its environment's inventory
- **THEN** every resource the service root manages in that environment is covered by the read actions its type needs, with `cloudwatch:DescribeAlarms` for the alarms coming only from the statement `CloudWatchDescribeAlarms`, and every statement names only ARNs of that environment's resources, except the T4 statement and `CloudWatchDescribeAlarms`, which holds exactly the action `cloudwatch:DescribeAlarms` and exactly the resource `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, and is the only such statement in each policy

#### Scenario: Lambda updates are limited to its own function

- **WHEN** each CD policy is read
- **THEN** `lambda:UpdateFunctionCode` and `lambda:UpdateFunctionConfiguration` appear only with exactly its environment's function ARN, and the only other write actions are `iam:PassRole` (T5), its state object actions, and, on exactly its environment's KMS key ARN with the condition `kms:ViaService` `lambda.eu-west-2.amazonaws.com`, `kms:Encrypt` in one statement and `kms:CreateGrant` alone in another that also has `Bool` `kms:GrantIsForAWSResource` `true`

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
- **THEN** no action contains `*`, and no action's name starts with `Create`, `Delete`, `Remove`, `Detach`, `Put`, `Schedule` or `Disable`, except `s3:PutObject` and `s3:DeleteObject` as the state scenario allows and `kms:CreateGrant` as the Lambda scenario allows, and no statement uses `NotAction` or `NotResource`
