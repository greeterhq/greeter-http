# Proposal

## Why

The first Terraform CD run (v0.5.33, run 50374859632) failed at "Terraform plan
(stage)". The refresh of the two composite alarms
(`module.observability.aws_cloudwatch_composite_alarm.fast_burn_page` and
`.slow_burn_ticket`) failed with `DescribeAlarms ... AccessDenied`. CloudTrail
shows that AWS evaluated the call on `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`,
not on the nine alarm ARNs the CD policies name. Nothing was applied, and both
environments still serve 0.5.32. CD cannot deploy until each CD role may call
`cloudwatch:DescribeAlarms` on that resource.

## What Changes

- In `infra/terraform/shared/policies/cd-deploy-stage.json` and
  `cd-deploy-prod.json`, a new statement `CloudWatchDescribeAlarms` allows only
  `cloudwatch:DescribeAlarms` on only
  `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`.
- `cloudwatch:DescribeAlarms` leaves the `CloudWatchAlarms` statement, which
  keeps only `cloudwatch:ListTagsForResource` on exactly the environment's nine
  alarm ARNs.
- Each CD role can therefore describe every alarm in the account, including the
  other environment's. This is the one read-only exception to "a CD policy
  names only its own environment's ARNs", and it is recorded as an accepted
  finding.
- The spec checks of both policies change to require exactly this, and nothing
  wider.
- `infra/terraform/shared/policies/README.md` and the runbook record the
  exception, that the IAM policy simulator is not evidence for this action, and
  that the user applies the shared root and reviews its plan by eye.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `slo-iam-policies`: "Each CD role can only read its own environment's SLO
  resources" moves `cloudwatch:DescribeAlarms` from the nine alarm ARNs to its
  own statement on `alarm:*`.
- `shared-iam-roles`: "Each CD role's policy allows a Terraform deploy of its
  own environment and nothing more" allows one statement besides T4 to name an
  ARN that is not one of its environment's resources: `CloudWatchDescribeAlarms`.

## Non-goals

- Changing `.github/workflows/cd.yml`, the service root
  `infra/terraform/greeter-http`, or any other statement of either CD policy.
- A wildcard resource for any action other than `cloudwatch:DescribeAlarms`.
- Changing the SLO report role, the T4 or T5 validations, or the shared gate.
- Applying the shared root, or running any command that reaches AWS. The user
  applies it from the runbook.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change).
- Changed: the two CD policy files, `spec/support/cd_deploy_policy_check.rb`,
  `spec/support/slo_iam_check.rb`, `infra/terraform/shared/policies/README.md`
  and `docs/runbooks/adopt-terraform.md`.
- AWS (applied by the user): the inline policies of `greeter-http-cd-stage` and
  `greeter-http-cd-deploy`. After the apply, the user re-runs CD for v0.5.33.
