# Spec Delta

## REMOVED Requirements

### Requirement: The CD role has exactly the CloudWatch permissions the SLO resources need

**Reason**: The requirement fixed the CloudWatch write statements that
`sam deploy` needed (`PutMetricAlarm`, `PutCompositeAlarm`, `DeleteAlarms`,
`PutDashboard`, `ListDashboards`) in `infra/cd-deploy-policy.json`, one policy
for one CD role covering both environments. This change gives each environment
its own CD role, and a Terraform deploy of the service root only reads the
alarms and the dashboard, so no CD role writes them.

**Migration**: Replaced by "Each CD role can only read its own environment's
SLO resources" below.
Alarm and dashboard changes are applied by the user from main, as
`docs/runbooks/adopt-terraform.md` describes.

## ADDED Requirements

### Requirement: Each CD role can only read its own environment's SLO resources

`spec/infra/slo_iam_spec.rb` SHALL check `policies/cd-deploy-prod.json` and
`policies/cd-deploy-stage.json` in `infra/terraform/shared`. Each SHALL allow
only `cloudwatch:DescribeAlarms` and `cloudwatch:ListTagsForResource` on exactly
its environment's alarm ARNs and `cloudwatch:GetDashboard` on exactly its
dashboard ARN. No CD role SHALL create, change or delete an alarm or dashboard.

#### Scenario: The alarm statement is exact

- **WHEN** each CD policy file is parsed
- **THEN** the statement `CloudWatchAlarms` has Effect `Allow`, exactly the actions `cloudwatch:DescribeAlarms` and `cloudwatch:ListTagsForResource`, and exactly the 9 alarm ARNs `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:<name>` of the nine alarms in that file's environment inventory, and none of the other environment's

#### Scenario: The dashboard statement is exact

- **WHEN** each CD policy file is parsed
- **THEN** `CloudWatchSloDashboard` has Effect `Allow`, exactly the action `cloudwatch:GetDashboard`, and exactly the one resource `arn:aws:cloudwatch::757721680185:dashboard/greeter-http-<env>-slo` of that file's environment

#### Scenario: No other CloudWatch action is allowed

- **WHEN** each CD policy file is parsed
- **THEN** no statement other than those two names a `cloudwatch:` action, and neither has a `Condition`, `NotAction` or `NotResource`

## MODIFIED Requirements

### Requirement: The report role has read-only permissions

`infra/terraform/shared/policies/slo-report.json` SHALL have exactly one
statement: `Allow` `cloudwatch:GetMetricData` on `*`, accepted because the
action has no resource-level permissions. It SHALL equal the report role's live
inline policy in `infra/terraform/inventory/shared.json`, so its import changes
nothing.

#### Scenario: The permissions policy is exact

- **WHEN** `infra/terraform/shared/policies/slo-report.json` is parsed
- **THEN** it has the version `2012-10-17` and exactly one statement, with Effect `Allow`, exactly the action `cloudwatch:GetMetricData`, Resource `*`, and no `Condition`, and it equals the live policy `greeter-http-slo-report` in `shared.json`

### Requirement: The report role trusts only this repository's main branch

`infra/terraform/shared/shared.tfvars` SHALL give the report role exactly one
OIDC subject, the immutable subject of this repository's main branch, from
which the `github-oidc-role` module builds a trust policy that allows only
`sts:AssumeRoleWithWebIdentity` with `StringEquals` on that subject and the
`sts.amazonaws.com` audience.

#### Scenario: The trust policy is exact

- **WHEN** `infra/terraform/shared/shared.tfvars` is read
- **THEN** the report role's subjects are exactly `["repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main"]`, the immutable subject GitHub sends for this repository, which uses `use_immutable_subject: true`, and it equals the `sub` of the live trust policy in `shared.json`
- **AND** the OIDC provider ARN is `arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com`

#### Scenario: The old repository subject is rejected

- **WHEN** the report role's subject is `repo:greeterhq/greeter-http:ref:refs/heads/main`
- **THEN** the spec fails and names the subject found and the immutable subject expected
- **AND** the earlier form fails because GitHub no longer sends it and AWS refuses the token

### Requirement: An extra grant in any of these policies fails rspec

The spec SHALL fail when either CD policy's CloudWatch statements, the report
policy or the report role's subjects gain an action, a resource, a statement,
a condition or a subject beyond the requirements above, and the failure SHALL
name the file and the extra item.

#### Scenario: An extra action fails

- **WHEN** the report policy also allows `cloudwatch:GetMetricStatistics`, or `CloudWatchSloDashboard` in either CD policy also allows `cloudwatch:PutDashboard`
- **THEN** the spec fails and names the file and the action

#### Scenario: An extra resource fails

- **WHEN** `CloudWatchSloDashboard` in either CD policy also lists `arn:aws:cloudwatch::757721680185:dashboard/*` or the other environment's dashboard
- **THEN** the spec fails and names the statement and the resource

#### Scenario: An extra statement fails

- **WHEN** the report policy has a second statement
- **THEN** the spec fails and names the file

#### Scenario: A looser trust condition fails

- **WHEN** the report role has a second subject, or a subject containing `*`, such as `repo:greeterhq/greeter-http:*`
- **THEN** the spec fails and names the subject

