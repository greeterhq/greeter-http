## Why

A pull request that changes `infra/terraform/greeter-http` shows the reviewer
what would change (plan-on-pull-request) but not what it would cost. The
sibling repository `greeter-infra-modules` already posts an Infracost comment on
each pull request. This change gives greeter-http the same comment for stage
and prod.

The cost job must not widen the AWS trust surface. The plan role is read-only
and only plan jobs assume it. Infracost therefore reads the Terraform code of
the base and the head, not a plan, and its job holds no AWS access. The
repository is public and the token is a secret, so the job is limited to one
secret, passed to one step.

## What Changes

- **`.github/workflows/cost.yml`.** Runs on `pull_request` (opened,
  synchronize, reopened) with top-level `permissions: {}`. One job,
  `Infracost`, with `contents: read` and `pull-requests: write`. It checks out
  the base and the head without persisted credentials, checks whether the
  secret `INFRACOST_CLI_AUTHENTICATION_TOKEN` is present, and runs
  `infracost/actions/diff` only when it is. An empty token (a fork or a
  Dependabot pull request) writes one fixed notice and the job passes. The
  check is not required.
- **`infracost.yml`.** A static config at the repository root with exactly two
  projects, `greeter-http-stage` and `greeter-http-prod`, each the
  `infra/terraform/greeter-http` root with its own tfvars file.
- **Tests** that pin the workflow's shape, the token's reach, the config file
  and the exact action SHA and image digest, and that no workflow uses
  `pull_request_target`, `secrets: inherit` or `toJSON(secrets)`.
- **Runbook.** A section "Cost on pull request" in
  `docs/runbooks/adopt-terraform.md`: create the token, set the secret, open a
  test pull request, revoke and rotate.

## Capabilities

### New Capabilities

- `cost-on-pull-request`: the cost workflow and its token handling, the
  Infracost config, the pins, the workflow-wide ban on bulk secret access, and
  the runbook section.

### Modified Capabilities

None. `plan-on-pull-request` is not changed by this change.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected, and no
  file under `lib/` changes. `greeter-infra-modules` is read, not changed.
- New files: `.github/workflows/cost.yml`, `infracost.yml`, the tests and the
  support file in `tasks.md` group 1.
- Changed files: `docs/runbooks/adopt-terraform.md`.
- Not changed: `cd.yml`, `drift.yml`, `plan.yml`, `ci.yml`, everything under
  `bin/`, `policy/`, the shared root and the greeter-http root.
- GitHub settings the user makes: one repository secret
  (`INFRACOST_CLI_AUTHENTICATION_TOKEN`). No ruleset change.
- Outside GitHub: one CLI v2 token named `greeter-http-ci` in Infracost Cloud.
  Nothing in AWS changes.

## Non-goals

- No conftest, no plan policies and no change to `plan.yml`, `bin/tf-check` or
  the CI `Terraform` job. They belong to the later change
  `policy-on-pull-request`.
- Infracost does not read a Terraform plan, and no plan file or plan JSON
  reaches the cost job.
- Infracost is not a required status check, and the ruleset `main-protection`
  does not change.
- No `pull_request_target`, no `secrets: inherit`, no `toJSON(secrets)` and no
  `secrets[` bracket form, in any workflow.
- No `closed` trigger, so the Infracost dashboard does not mark a pull
  request merged or closed (design.md D4).
- No usage file, no budgets and no cost policies in Infracost Cloud.
- No change to the HTTP or CLI contract.
