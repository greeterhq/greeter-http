# Design

## Context

See proposal.md for why. Facts this design depends on:

- **The failure.** CD run 50374859632 (v0.5.33) failed at "Terraform plan
  (stage)". The refreshes of
  `module.observability.aws_cloudwatch_composite_alarm.fast_burn_page` and
  `.slow_burn_ticket` failed with `DescribeAlarms ... AccessDenied`. The seven
  metric alarms refreshed. Nothing was applied, and both environments still
  serve 0.5.32.
- **The evidence.** CloudTrail records the denial on the resource
  `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, with "no identity-based
  policy allows the cloudwatch:DescribeAlarms action". The `CloudWatchAlarms`
  statement of both CD policies already lists all nine alarm ARNs, the two
  composite alarms included. So the request that refreshes a composite alarm is
  authorized against `alarm:*`, and no list of named alarm ARNs can allow it.
- **The simulator is wrong here.** `aws iam simulate-principal-policy` reports
  `allowed` for `cloudwatch:DescribeAlarms` on the composite alarms' ARNs with
  today's policy, so it cannot be used as evidence for this action. The
  runbook's simulator step (Adopt the shared roles, step 6) was how the read
  list was checked, which is why this was missed.
- **Today's policies** (`infra/terraform/shared/policies/cd-deploy-<env>.json`):
  `CloudWatchAlarms` allows `cloudwatch:DescribeAlarms` and
  `cloudwatch:ListTagsForResource` on the environment's nine alarm ARNs. The
  other statements whose resource holds `*` are `LogsDescribe`
  (`logs:DescribeLogGroups` on `"*"`, T4) and `ApiRead` (`apigateway:GET` on
  `/apis/<id>/*`, the API's own sub-resources). Neither changes.
- **Checks that pin the policies today:**
  - `spec/support/cd_deploy_policy_check.rb` (used by
    `spec/infra/cd_deploy_policy_spec.rb`): `READS[:alarm]` requires both
    actions on every alarm ARN, and `foreign_names` fails any statement but T4
    that names an ARN outside the environment's resources.
  - `spec/support/slo_iam_check.rb` (used by `spec/infra/slo_iam_spec.rb`):
    `ALARM_ACTIONS` and the golden `CloudWatchAlarms` statement hold both
    actions, and `other_cloudwatch` fails any `cloudwatch:` action outside
    `SLO_SIDS`.
  - `infra/terraform/shared/variables.tf`: the T4 validation matches only a
    `Resource` of exactly `"*"`, the T5 validation only `iam:PassRole`, and the
    wildcard validation only actions. None of them rejects `alarm:*`, so the
    shared Terraform tests in `infra/terraform/shared/tests/` need no change.
  - `bin/iam-check` reads only `infra/template.yaml` (the SAM function role),
    not these files.
  - `bin/tf-check` runs checkov on the shared root. Its wildcard-resource
    checks match a `Resource` of exactly `"*"`, so no new finding is expected;
    task 4.4 confirms it.

## Goals / Non-Goals

**Goals:**
- Each CD role can refresh both composite alarms, with the smallest grant that
  the CloudTrail evidence allows.
- The checks fail on any wider grant: another action on `alarm:*`, another
  resource in `CloudWatchDescribeAlarms`, or `DescribeAlarms` left in
  `CloudWatchAlarms`.

**Non-Goals:**
- A wildcard resource for any other action.
- Changing the T4, T5 or wildcard-action validations of the shared root.

## Decisions

### D1. A separate statement for DescribeAlarms on alarm:*

Each CD policy gets the statement:

```json
{
  "Sid": "CloudWatchDescribeAlarms",
  "Effect": "Allow",
  "Action": ["cloudwatch:DescribeAlarms"],
  "Resource": ["arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*"]
}
```

and `CloudWatchAlarms` keeps only `cloudwatch:ListTagsForResource` on the nine
ARNs. A separate statement keeps `ListTagsForResource` on the named ARNs, and
lets the checks pin the one wildcard to exactly one action.

Alternatives considered:
- Add `alarm:*` to the `Resource` list of `CloudWatchAlarms`. Rejected: it
  would also give `cloudwatch:ListTagsForResource` on every alarm in the
  account.
- `Resource "*"` under T4. Rejected: `alarm:*` is what CloudTrail shows, and it
  is narrower than `"*"`, which also covers dashboards, metric streams and
  every other CloudWatch resource type.
- A narrower pattern such as `alarm:greeter-http-stage-*`. Rejected: the
  denial is recorded on `alarm:*` itself, so a narrower pattern would not match
  the request and the plan would still fail.

### D2. The checks pin exactly one exception

- `cd_deploy_policy_check.rb`: `READS[:alarm]` becomes
  `cloudwatch:ListTagsForResource` only. A new check requires exactly one
  statement `CloudWatchDescribeAlarms` with exactly the action
  `cloudwatch:DescribeAlarms` and exactly the resource
  `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, and no other statement
  that names `cloudwatch:DescribeAlarms`. `foreign_names` exempts only a
  statement that matches it exactly (Sid, action and resource), as it exempts
  the T4 statement.
- `slo_iam_check.rb`: `ALARM_ACTIONS` drops `cloudwatch:DescribeAlarms`. A
  golden `CloudWatchDescribeAlarms` statement is added to the CD golden policy,
  and its Sid to `SLO_SIDS`, so `other_cloudwatch` accepts it and nothing else.

These follow the two MODIFIED scenarios in `specs/`.

## Security considerations

| ID | Severity | Finding | Disposition |
| --- | --- | --- | --- |
| R1 | Low | Each CD role can call `cloudwatch:DescribeAlarms` on every alarm in the account, the other environment's included. It reads alarm configuration and state (names, metrics, thresholds, actions such as SNS topic ARNs). Today a stage token can reach no prod resource. | Accepted by the user. CloudTrail records the denial on `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*` even though all nine ARNs were already allowed, so no narrower resource works (D1). The action is read-only: it changes nothing and returns no metric data or secret. It is the only action with a wildcard resource that this change adds; the existing wildcards (`logs:DescribeLogGroups` on `"*"` under T4, and `apigateway:GET` on the environment's own `/apis/<id>/*`) are unchanged. The checks of D2 fail on any other action or resource in that statement. `policies/README.md` names this exception. |
| R2 | Info | The IAM policy simulator says `allowed` for this action with today's policy. | Accepted: the runbook says the simulator is not evidence for `cloudwatch:DescribeAlarms`, and CloudTrail is. The first CD plan after the apply proves the fix. |

Checklist items with no finding: no HTTP handler, telemetry, greeter-core,
event payload, token or workflow change. No write action is added.

## Risks / Trade-offs

- [Another refresh call is also authorized against a wildcard resource] →
  The next CD plan shows it as `AccessDenied` before anything is applied. The
  fix follows the README advice: scope it to the exact ARN, unless CloudTrail
  shows the denial on a wildcard resource.
- [The shared plan is not gated by a tool] → `bin/tf-plan-check --shared`
  accepts only the adoption plan until `detect-drift` changes the shared gate,
  so the user reviews this plan by eye. Its only changes must be the `policy`
  of the two CD role policies (task 3.3).

## Migration Plan

1. Merge this change.
2. The user plans the shared root from main, reviews the plan by eye (only the
   two CD role policies' `policy` change), and applies it.
3. The user re-runs CD for v0.5.33. The stage plan is the proof: both
   composite alarms refresh.

To undo it, revert the change and apply the shared root again; the CD plan then
fails as before, and nothing else changes.
