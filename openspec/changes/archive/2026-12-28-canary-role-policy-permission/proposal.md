# Proposal

## Why

greeter-infra-modules v0.2.0 limits the canary role's `cloudwatch:PutMetricData`
to the namespace `CloudWatchSynthetics`
(`module.observability.aws_iam_role_policy.canary`). When a later change moves
`infra/terraform/greeter-http` to v0.2.0, the plan of each environment updates
that one resource in place. The two CD roles (`greeter-http-cd-stage`,
`greeter-http-cd-deploy`) have no `iam:PutRolePolicy`, so "Apply on merge" would
fail at the apply with `AccessDenied`. The apply-on-merge design (D9) says a
missing CD permission is added first, in its own pull request, and applied from
the shared root. This change is that permission only. It does not move
greeter-http to v0.2.0.

## What Changes

- In `infra/terraform/shared/policies/cd-deploy-stage.json` and
  `cd-deploy-prod.json`, one new statement directly after `IamRead`:
  `PutCanaryRolePolicy`, Effect `Allow`, the one action `iam:PutRolePolicy`,
  and as `Resource` a list with exactly one ARN, that environment's canary role
  (`canary.ExecutionRoleArn` in its inventory). No `Condition`: `PutRolePolicy`
  has no condition key for the policy's name. No other statement changes.
- No other IAM write is added: no `iam:AttachRolePolicy`,
  `iam:UpdateAssumeRolePolicy`, `iam:DeleteRolePolicy`, `iam:CreateRole`,
  `iam:PutRolePermissionsBoundary`, no `iam:PassRole` for a canary role, and
  nothing for the function role.
- The spec checks of both policies change to require exactly this statement
  and no other `iam:PutRolePolicy` (design.md D6).
- `infra/terraform/shared/policies/README.md` gets a row for
  `PutCanaryRolePolicy`, its paragraph that says the role changes no other
  attribute is corrected, and the residual risk of the grant is stated.
- `docs/runbooks/adopt-terraform.md`, "Apply a change to the CD policies", takes
  this change as its current example and says that the change moving
  greeter-http to greeter-infra-modules v0.2.0 must not merge before the apply
  succeeds.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `shared-iam-roles`: "Each CD role's policy allows a Terraform deploy of its
  own environment and nothing more" allows writing the role's own canary role's
  inline policy, in one statement, and a new scenario "Role policy writes are
  limited to its own canary role" specifies it.

## Non-goals

- Moving `infra/terraform/greeter-http` to greeter-infra-modules v0.2.0, or
  changing any module version or `ref`.
- Changing `drift.json`, `slo-report.json`, `variables.tf`, `main.tf` or
  `shared.tfvars`. The drift and plan roles only read.
- Any IAM write besides `iam:PutRolePolicy` on the one canary role, and any
  permission on the function role.
- A permissions boundary on the canary role. The security review records it as
  a possible later change (design.md S5).
- Applying the shared root, committing, cutting a release, or running any
  command that reaches AWS.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change).
- Changed: the two CD policy files, `spec/support/cd_deploy_policy_check.rb`,
  `spec/infra/cd_deploy_policy_spec.rb`,
  `infra/terraform/shared/policies/README.md` and
  `docs/runbooks/adopt-terraform.md`.
- Each CD policy file stays under 10,240 characters without whitespace: 8,789
  (prod) and 8,831 (stage) after the change.
- Merging starts no apply run: no path that triggers
  `.github/workflows/apply.yml` changes (its paths are
  `infra/terraform/greeter-http/**`, `bin/tf-plan-check`, `bin/package-lambda`,
  `.github/workflows/plan.yml` and `docs/slos.yaml`).
- AWS (applied by the user from `main`): the inline policies of
  `greeter-http-cd-stage` and `greeter-http-cd-deploy`. The change that moves
  greeter-http to v0.2.0 must not merge before that apply succeeds.
