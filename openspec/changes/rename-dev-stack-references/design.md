# Design

## Context

See proposal.md for why. The stack name reaches this repository's files in
three ways:

- `infra/template.yaml` names alarms, the dashboard and the `Stack` dimension
  from `AWS::StackName`, so the template itself holds no stack name; only two
  comments name `greeter-http-dev`.
- `infra/cd-deploy-policy.json` holds the names literally: the CloudFormation
  stack ARN `greeter-http-dev/*`, the S3, IAM role and DynamoDB table patterns
  `greeter-http-dev-*`, and the dashboard ARN `greeter-http-dev-slo`.
  `spec/infra/slo_iam_spec.rb` pins the dashboard ARNs through
  `spec/support/slo_iam_check.rb` and the other statements through the frozen
  copy `spec/fixtures/slo/cd-deploy-policy-others.json`.
- Specs and fixtures use `greeter-http-dev` as example data
  (`spec/adapters/open_telemetry_telemetry_spec.rb`, `spec/fixtures/cold_start/`).

`bin/cold-start-gate` reads only the `cold starts` and `init mean` lines of a
report and names no stack, so it needs no change.

This change ships with `rename-dev-to-stage` in one pull request from
`change/rename-dev-to-stage`, based on `main` at
`a3b56b8ad67b69e328abc4d6ff33e4b8f0cddf40`.

## Goals / Non-Goals

**Goals:**
- The CD deploy policy and its document name only `greeter-http-stage` and
  `greeter-http-prod`, pinned by a spec (T1, T2).
- The specs, fixtures and support files that test those names expect stage.

**Non-Goals:**
- Any change to the policy's actions, statement ids or structure, or to any
  template resource.
- The AWS profile default `greeter-dev` in `perf/cloudwatch_init_duration.rb`
  is a local profile name, not the environment, and stays unchanged (owner's
  decision). The header comment of `perf/k6/slo.js` is renamed by
  `rename-dev-to-stage` (its task 2.11).
- `docs/observability.md`. It also describes the renamed CD jobs, so per the
  owner's rule it is edited in `rename-dev-to-stage` (its task 2.10), including
  its one stack reference ("so dev and prod ... write separate series").

## Decisions

### D1. Rename the resource patterns one for one

Each of the five `greeter-http-dev` resources in `infra/cd-deploy-policy.json`
becomes the same pattern with `greeter-http-stage`. No pattern is widened (for
example to `greeter-http-*`) and none is added. Alternative considered: keep the
dev patterns next to the stage ones until the old stack is deleted. Rejected:
the owner asked for a policy that names only stage and prod, and CD no longer
deploys to dev.

### D2. The frozen copy changes in the same commit as the policy

`cd-deploy-policy-others.json` is the "before" copy that pins the statements
this capability does not own. It gets the same four substitutions as the
policy (the dashboard ARN lives in `slo_iam_check.rb`). Because both sides move
in one pull request, the spec alone cannot show that nothing else changed in
those statements; task 3.2 checks the diff of the policy against `main`.

### D3. The cold-start fixtures are test data

The fixtures under `spec/fixtures/cold_start/` are report text whose header line
names the function `greeter-http-dev-GreeterFunction-1InZLkwnskyH`. The gate
ignores that line. The headers change to `greeter-http-stage-...`, and
`before-dev.txt` becomes `before-stage.txt`. The numbers were measured on the
old dev stack, so the spec comment stops saying which stack measured them
instead of claiming the stage stack did.

### D4. The cold-start requirement is shortened by two words

A plain rename takes its text from 496 to 500 characters. Dropping "either" and
the second "to" in "either to accept the regression (...) or to change the
design" gives 490 characters and the same two options.

Old text (496 characters):

> The script `bin/cold-start-gate BEFORE AFTER` SHALL compare the mean Init Duration
> in two `perf/cloudwatch_init_duration.rb` reports of `greeter-http-dev` (7 days,
> `WINDOW_MINUTES=10080`). It reads the `cold starts` and `init mean` lines of each
> report. The release SHALL NOT go beyond dev unless the script exits 0, and an
> above-gate result SHALL stop for the owner's decision, either to accept the
> regression (recorded in `docs/adr/0003-telemetry-port-and-backends.md`) or to
> change the design.

New text (490 characters):

> The script `bin/cold-start-gate BEFORE AFTER` SHALL compare the mean Init Duration
> in two `perf/cloudwatch_init_duration.rb` reports of `greeter-http-stage` (7 days,
> `WINDOW_MINUTES=10080`). It reads the `cold starts` and `init mean` lines of each
> report. The release SHALL NOT go beyond stage unless the script exits 0, and an
> above-gate result SHALL stop for the owner's decision, to accept the
> regression (recorded in `docs/adr/0003-telemetry-port-and-backends.md`) or
> change the design.

### D5. Requirement names and scenario headings are kept (accepted by the owner)

Every MODIFIED block keeps its main-spec requirement name and scenario headings
exactly, as `openspec validate --strict` requires. The owner accepted keeping
names and headings that say dev. In this change none of them does, so no
requirement or scenario slug changes.

### D6. "This change" in "Other statements of the CD policy are untouched"

The scenario's wording, "equal to their content before this change", is kept
word for word (owner's decision). In that scenario, "this change" means the
change that introduced the requirement (`add-slos`), not
`rename-dev-stack-references`.

## Risks / Trade-offs

- [The CD role still has the old permissions policy when the first release
  deploys to `greeter-http-stage`] → `sam deploy` fails with `AccessDenied` on
  the stage stack's resources and CloudFormation rolls back. Nothing is
  deployed. Re-attach the policy at merge (Migration Plan).
- [The old `greeter-http-dev` stack and its `greeter-http-dev-slo` dashboard
  stay in the account] → the CD role can no longer update or delete them. An
  admin deletes them later; that is outside this change.

## Migration Plan

1. At merge, by the owner (an IAM change, outside this pull request): re-attach
   the permissions policy with the command in `infra/cd-deploy-policy.md`
   (`aws iam put-role-policy --role-name greeter-http-cd-deploy --policy-name greeter-http-cd-deploy --policy-document file://infra/cd-deploy-policy.json`),
   together with the trust policy update from `rename-dev-to-stage`.
2. The next release deploys to `greeter-http-stage`; its first deploy creates or
   updates `greeter-http-stage-slo`.
3. Rollback: revert the merge commit and re-attach the old policy. Nothing is
   deleted by this change.

## Security considerations

Review of this change against `.kiro/steering/security-review.md` and the
workspace rules on security and AWS adapters ("IAM: least privilege, no `*` in
Action or Resource").

**Scope checked and found clear.** No handler, input, error body, log or
telemetry content changes; the `Stack` dimension carries a stack name, not a
guest name, and no guest name is logged. No adapter code, AWS client or
greeter-core dependency changes. No action pin, token or event payload is
involved.

| # | Finding | Severity | Needs code? | Where it is handled |
| --- | --- | --- | --- | --- |
| T1 | The deploy policy grants on `greeter-http-dev` resources the CD role no longer deploys. Renaming them to `greeter-http-stage` keeps the role at exactly two stacks. | Improvement | Yes | Tasks 1.5 (spec) and 2.1. |
| T2 | A rename could widen a pattern by accident, for example `greeter-http-*` on IAM roles, which would let the role create and pass roles for any `greeter-http-` prefix. `iam:PassRole` is the most sensitive grant here. | High if it happens | Yes | Task 1.5 adds an untagged RSpec example that pins every `greeter-http` resource to stage, prod or the unchanged SNS pattern; tasks 2.1 and 3.1. |
| T3 | The frozen copy `cd-deploy-policy-others.json` moves with the policy, so `slo_iam_spec.rb` cannot by itself catch another edit to those statements in this pull request. | Medium | Yes (check) | Task 3.2 compares the diff with `main`. |
| T4 | Eight statements use `"Resource": "*"`, against the rule "no `*` in Action or Resource". | Medium | Yes | Deferred (see below). |
| T5 | `iam:PassRole` has no `iam:PassedToService` condition. | Medium | Yes | Deferred (see below). |
| T6 | The permissions policy in the repository and the one attached in AWS can drift: nothing compares them. | Low | No (an IAM action by the owner) | Workflow follow-up: re-attach at merge, then compare with `aws iam get-role-policy --role-name greeter-http-cd-deploy --policy-name greeter-http-cd-deploy`. |
| T7 | The SNS statement keeps `greeter-http-*`, which names no environment and is unchanged. | Info | No | Recorded only. |
| T8 | The old stack's resources remain, and the CD role loses access to them. That is least privilege, not a gap; deleting them needs an admin. | Info | No | Risks above. |

## Deferred

No task and no separate change now (owner's decision). The CD role moves to the
`github-oidc-role` Terraform module in Card 7, which applies the shared IAM
rule.

- **T4.** Eight statements of `infra/cd-deploy-policy.json` use
  `"Resource": "*"`: `CloudFormationReadOnlyGlobal`, `Lambda`, `ApiGatewayV2`,
  `KmsKey`, `CloudWatchLogs`, `CloudWatchAlarms`, `CloudWatchListDashboards` and
  `SyntheticsCanary`. Some actions have no resource type
  (`cloudformation:ListStacks`, `cloudformation:ValidateTemplate`,
  `cloudwatch:ListDashboards`, `kms:CreateKey`). The `slo-iam-policies`
  requirement currently requires `CloudWatchAlarms` and
  `CloudWatchListDashboards` on `*`.
- **T5.** `iam:PassRole` on `role/greeter-http-stage-*` and
  `role/greeter-http-prod-*` has no `iam:PassedToService` condition, so the role
  may pass those roles to any service. The `slo-iam-policies` scenario "Other
  statements of the CD policy are untouched" currently forbids a `Condition` on
  any statement.
