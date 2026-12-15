# Proposal

## Why

The pre-production stack is now `greeter-http-stage`; it already exists. The
telemetry requirement, the SLO alarm and dashboard requirements, the CD deploy
policy and the cold-start gate still name the old stack `greeter-http-dev`, so
the CD role would not be allowed to manage the stage stack's resources and the
specs would describe a stack that is no longer deployed. This change renames
those stack references. Behaviour does not change.

This change ships together with `rename-dev-to-stage` in one pull request from
the branch `change/rename-dev-to-stage`. That change renames the environment,
the CD jobs, the ZAP target and the OIDC trust policy.

## What Changes

- `infra/cd-deploy-policy.json`: every `greeter-http-dev` resource pattern
  becomes `greeter-http-stage` (the CloudFormation stack, the S3 bucket, IAM
  role and DynamoDB table patterns, and the dashboard `greeter-http-dev-slo`,
  which becomes `greeter-http-stage-slo`). Actions and statement structure are
  unchanged.
- `infra/cd-deploy-policy.md`: the stack names, the `{dev,prod}` patterns, the
  dashboard names and "the first dev deploy" say stage.
- `infra/template.yaml`: the two comments that name the dev stack say stage.
  No resource, parameter or value changes.
- The cold-start gate: its requirement and its test fixtures name
  `greeter-http-stage`. `bin/cold-start-gate` itself names no stack and does not
  change.
- The RSpec examples, fixtures and `spec/support/slo_iam_check.rb` that test
  these files expect the new names.
- The OpenSpec requirements that name the dev stack are modified to the new
  names. Requirement names stay exactly as they are. "Cold start is gated on the
  mean Init Duration" also drops the words "either" and the second "to", so
  that its text is 490 characters with the same meaning.

## Non-goals

- No behaviour change: the template's resources, the policy's actions and the
  gate's thresholds and exit codes stay as they are.
- No requirement is renamed.
- `docs/observability.md` is edited by `rename-dev-to-stage`, not here, because
  it describes both the stack and the renamed CD jobs (see design.md).
- The CD jobs, the GitHub environment, the ZAP target, `bin/zap-target`,
  `bin/last-good-release` and `trust.json` belong to `rename-dev-to-stage`.
- Deleting the old `greeter-http-dev` stack or its dashboard.
- The AWS profile default `greeter-dev` in `perf/cloudwatch_init_duration.rb`,
  which is a local profile name and not the environment. (The header comment of
  `perf/k6/slo.js` is renamed by `rename-dev-to-stage`.)
- Narrowing the deploy policy's `*` resources or conditioning `iam:PassRole`
  (deferred to Card 7; see design.md).
- "dev" meaning development, `docs/adr/` and `openspec/changes/archive/` are left
  alone.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `request-telemetry`: "Metrics are emitted as CloudWatch EMF lines" uses
  `greeter-http-stage` as its example stack; "Cold start is gated on the mean
  Init Duration" names `greeter-http-stage` and stage.
- `slo-alerting`: "Burn-rate alarms measure the error ratio on the EMF metrics"
  and "A dashboard shows the SLI, the error budget and the burn rate" name
  `greeter-http-stage` and `greeter-http-stage-slo`.
- `slo-iam-policies`: "The CD role has exactly the CloudWatch permissions the
  SLO resources need" names the dashboard ARN `greeter-http-stage-slo`.

## Impact

- Repositories: greeter-http only. greeter-core is not affected.
- AWS: the CD role's permissions policy must be re-attached from
  `infra/cd-deploy-policy.json` when this change merges, so the role can manage
  `greeter-http-stage` and can no longer manage `greeter-http-dev` (see
  design.md, Migration Plan).
- Tests: `spec/infra/slo_iam_spec.rb` (through `spec/support/slo_iam_check.rb`
  and `spec/fixtures/slo/cd-deploy-policy-others.json`),
  `spec/adapters/open_telemetry_telemetry_spec.rb`,
  `spec/bin/cold_start_gate_spec.rb` and `spec/fixtures/cold_start/`.
