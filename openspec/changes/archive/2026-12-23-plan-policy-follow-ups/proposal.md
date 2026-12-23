# Proposal

## Why

The plan policies of `policy/plan/` left two gaps. `iam-wildcard-resource`
denies only the Resource `*`, so a statement on `arn:aws:s3:::*` or
`arn:aws:dynamodb:eu-west-2:111111111111:table/*` passes for any action. And the
policies run only on the plan of a pull request, where a value that is not
known yet, such as a policy that names an ARN the plan has not created, passes
unchecked; nothing checks the configuration that is applied. Both gaps are
decided; this change closes them.

## What Changes

- A tenth rule, `iam-broad-resource`, in `policy/plan/iam.rego`. It reads the
  same statements as `iam-wildcard-resource` and denies an Allow statement
  that has a broad Resource string and an Action off the existing allowlist of
  five actions. The allowlist does not change.
- The count "nine" becomes "ten" in the scenarios and text of `plan-policies`
  and `plan-on-pull-request`, in `spec/support/policy_plan.rb` (`RULE_IDS` and
  `every_rule_broken`), and in the runbook, which gets one sentence on how to
  fix `iam-broad-resource`.
- `.github/workflows/drift.yml` checks its plan with conftest. It installs
  conftest from the main checkout before the AWS credentials step, writes the
  plan to a file, and a new step `Check the drift plan against the policies`
  runs `terraform show -json` and conftest with the policies of `main`, writes
  `policy:` lines to the job summary and fails the job on a denial or an error.
- The runbook says, under "When drift is reported", that a stricter policy on
  `main` can fail the nightly run before the next release, that this is
  intended, and what to do.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `plan-policies`: MODIFIED the requirement with the rule id scenario (nine
  becomes ten); ADDED a requirement for `iam-broad-resource`.
- `plan-on-pull-request`: MODIFIED "The runbook explains a policy denial" (nine
  becomes ten).
- `drift-detection`: ADDED requirements for the plan file, the policy check and
  the runbook text. No existing requirement text becomes wrong, so none is
  modified.

## Non-goals

- Default tags, and the shared root: its policies are not planned by the plan
  or drift jobs.
- Any change to `plan.yml`, `apply.yml`, `cd.yml` or anything under
  `infra/terraform`.
- New actions, secrets or permissions. `drift.yml` keeps `id-token: write` and
  `contents: read` only.
- A change to the allowlist of five actions, or to any of the nine existing
  rules.
- A check of a trust policy, a resource policy, a `Condition` or a `Principal`.

## Impact

- Repos: `greeter-http` only. `greeter-infra-modules` is read at tag `v0.1.0`
  (commit `2ea83eaebbbd528d61875803761bb2b8db5983e8`) and not changed.
  `greeter-core` is not affected.
- Code: `policy/plan/iam.rego`, `.github/workflows/drift.yml`,
  `docs/runbooks/adopt-terraform.md`.
- Tests: `policy/plan/iam_test.rego`, `spec/policy/plan_policy_spec.rb`,
  `spec/support/policy_plan.rb`, `spec/workflows/drift_workflow_spec.rb`,
  `spec/fixtures/drift/bin/terraform`,
  `spec/docs/policy_on_pull_request_runbook_spec.rb`,
  `spec/docs/detect_drift_docs_spec.rb`.
- After the merge, `main` carries the tenth rule, so the plan checks of every
  later pull request that plans apply it (see design.md, S8).
