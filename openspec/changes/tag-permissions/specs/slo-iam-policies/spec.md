# Spec Delta

## MODIFIED Requirements

### Requirement: Each CD role can only read its own environment's SLO resources

`spec/infra/slo_iam_spec.rb` SHALL check `policies/cd-deploy-prod.json` and
`policies/cd-deploy-stage.json` in `infra/terraform/shared`. Each SHALL allow
only `cloudwatch:ListTagsForResource` on exactly its environment's alarm ARNs,
`cloudwatch:DescribeAlarms` only on
`arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, and
`cloudwatch:GetDashboard` on exactly its dashboard ARN. No CD role SHALL create,
change or delete an alarm or dashboard, except `cloudwatch:TagResource` in
`TagOwnResources`.

#### Scenario: The alarm statement is exact

- **WHEN** each CD policy file is parsed
- **THEN** the statement `CloudWatchAlarms` has Effect `Allow`, exactly the action `cloudwatch:ListTagsForResource`, and exactly the 9 alarm ARNs `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:<name>` of the nine alarms in that file's environment inventory, and none of the other environment's, and the statement `CloudWatchDescribeAlarms` has Effect `Allow`, exactly the action `cloudwatch:DescribeAlarms`, and exactly the one resource `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`

#### Scenario: The dashboard statement is exact

- **WHEN** each CD policy file is parsed
- **THEN** `CloudWatchSloDashboard` has Effect `Allow`, exactly the action `cloudwatch:GetDashboard`, and exactly the one resource `arn:aws:cloudwatch::757721680185:dashboard/greeter-http-<env>-slo` of that file's environment

#### Scenario: No other CloudWatch action is allowed

- **WHEN** each CD policy file is parsed
- **THEN** no statement other than `CloudWatchAlarms`, `CloudWatchDescribeAlarms`, `CloudWatchSloDashboard` and `TagOwnResources` names a `cloudwatch:` action, the only `cloudwatch:` action in `TagOwnResources` is `cloudwatch:TagResource`, and none of the first three has a `Condition`, `NotAction` or `NotResource`
