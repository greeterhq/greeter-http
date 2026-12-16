# slo-iam-policies Specification

## Purpose
Pins the IAM policies this feature adds or changes (the CD role's CloudWatch
permissions and the weekly report role) to exactly what they need, so an extra
action, resource, statement or condition fails a spec.

## Requirements

### Requirement: The CD role has exactly the CloudWatch permissions the SLO resources need

`spec/infra/slo_iam_spec.rb` SHALL check `infra/cd-deploy-policy.json`. The
`CloudWatchAlarms` statement SHALL have exactly its current six actions plus
`cloudwatch:PutCompositeAlarm`, on `*`, which AWS gives no narrower scope. The
statement `CloudWatchSloDashboard` SHALL allow exactly the dashboard actions on
exactly the two dashboard ARNs. The statement `CloudWatchListDashboards` SHALL
allow exactly `cloudwatch:ListDashboards` on `*`, an action with no resource type.

#### Scenario: CloudWatchAlarms gains only PutCompositeAlarm

- **WHEN** `infra/cd-deploy-policy.json` is parsed
- **THEN** the `CloudWatchAlarms` statement has exactly `cloudwatch:PutMetricAlarm`, `cloudwatch:PutCompositeAlarm`, `cloudwatch:DeleteAlarms`, `cloudwatch:DescribeAlarms`, `cloudwatch:TagResource`, `cloudwatch:UntagResource` and `cloudwatch:ListTagsForResource`, with Resource `*`

#### Scenario: The dashboard statement is exact

- **WHEN** `infra/cd-deploy-policy.json` is parsed
- **THEN** `CloudWatchSloDashboard` has Effect `Allow`, exactly the actions `cloudwatch:PutDashboard`, `cloudwatch:GetDashboard` and `cloudwatch:DeleteDashboards`, and exactly the resources `arn:aws:cloudwatch::757721680185:dashboard/greeter-http-stage-slo` and `arn:aws:cloudwatch::757721680185:dashboard/greeter-http-prod-slo`

#### Scenario: The list statement is exact

- **WHEN** `infra/cd-deploy-policy.json` is parsed
- **THEN** `CloudWatchListDashboards` has Effect `Allow`, exactly the action `cloudwatch:ListDashboards` and Resource `*`

#### Scenario: Other statements of the CD policy are untouched

- **WHEN** `infra/cd-deploy-policy.json` is parsed
- **THEN** the statements other than those three are equal to their content before this change, and no statement carries a `Condition`, `NotAction` or `NotResource`

### Requirement: The report role has read-only permissions

`infra/slo-report-policy.json` SHALL have exactly one statement: `Allow`
`cloudwatch:GetMetricData` on `*`, accepted because the action has no
resource-level permissions.

#### Scenario: The permissions policy is exact

- **WHEN** `infra/slo-report-policy.json` is parsed
- **THEN** it has the version `2012-10-17` and exactly one statement, with Effect `Allow`, exactly the action `cloudwatch:GetMetricData`, Resource `*`, and no `Condition`

### Requirement: The report role trusts only this repository's main branch

`infra/slo-report-trust-policy.json` SHALL allow `sts:AssumeRoleWithWebIdentity` for this repository's main branch only, by the immutable subject GitHub sends for it, and nothing else.

#### Scenario: The trust policy is exact

- **WHEN** `infra/slo-report-trust-policy.json` is parsed
- **THEN** it has exactly one statement, with Effect `Allow`, the principal `Federated` equal to the GitHub OIDC provider `arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com` and nothing else in `Principal`, and the action `sts:AssumeRoleWithWebIdentity`
- **AND** it has a `Condition` with only `StringEquals`, which has exactly the keys `token.actions.githubusercontent.com:aud` and `token.actions.githubusercontent.com:sub`
- **AND** `aud` equals `sts.amazonaws.com` and `sub` equals `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`, the immutable subject GitHub sends for this repository, which uses `use_immutable_subject: true`

#### Scenario: The old repository subject is rejected

- **WHEN** the trust policy's `sub` is `repo:greeterhq/greeter-http:ref:refs/heads/main`
- **THEN** the spec fails and names the condition, the value found and the immutable subject expected
- **AND** the earlier form fails because GitHub no longer sends it and AWS refuses the token

### Requirement: An extra grant in any of these policies fails rspec

The spec SHALL fail when any of the three files gains an action, a resource, a
statement or a condition beyond the requirements above, and the failure SHALL name
the file and the extra item.

#### Scenario: An extra action fails

- **WHEN** the report permissions policy also allows `cloudwatch:GetMetricStatistics`, or `CloudWatchSloDashboard` also allows `cloudwatch:PutMetricStream`
- **THEN** the spec fails and names the file and the action

#### Scenario: An extra resource fails

- **WHEN** `CloudWatchSloDashboard` also lists `arn:aws:cloudwatch::757721680185:dashboard/*`
- **THEN** the spec fails and names the statement and the resource

#### Scenario: An extra statement fails

- **WHEN** the report permissions policy or the trust policy has a second statement
- **THEN** the spec fails and names the file

#### Scenario: A looser trust condition fails

- **WHEN** the trust policy's `sub` is `repo:greeterhq/greeter-http:*`, the operator is `StringLike`, the `aud` condition is missing, or another condition key is added
- **THEN** the spec fails and names the condition
