# Spec Delta

## MODIFIED Requirements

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
