## MODIFIED Requirements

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
