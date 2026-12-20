## Why

Stage and prod are managed only by `infra/terraform/greeter-http`, and CD
applies only Lambda code. Any other infrastructure change is planned and
applied by hand from `main` after merge, so a reviewer approves a Terraform
change without seeing what it does to the live resources. Drift detection
runs nightly on `main` and cannot help before merge.

This change plans every pull request that touches the root against the live
state of stage and prod, shows the reviewer which resources would change and
how, and blocks a pull request that would delete or replace a stateful
resource unless an admin or maintainer approves it with a label. The
repository is public, so no plan value may reach a log, a summary, a comment
or an artifact.

## What Changes

- **Shared root.** A new read-only role `greeter-http-plan` from the pinned
  `github-oidc-role` module. It trusts only this repository's `pull_request`
  OIDC subject and reuses `policies/drift.json` (no copy). Output
  `plan_role_arn`. `bin/tf-plan-check --shared` accepts a plan that creates
  exactly this role and its inline policy.
- **`bin/tf-plan-check --pull-request [--allow-stateful-destroy]`.** A new
  mode that prints the gate line, one line per changed resource with its
  action and attribute names, and `plan-digest: <sha256>`. It fails on a
  delete or replace of a stateful type unless the flag is given. `--release`
  and `--shared` keep their behaviour; only the shared `action` helper moves.
- **`.github/workflows/plan.yml`.** Runs on `pull_request`
  (opened, synchronize, reopened, labeled, unlabeled) when
  `infra/terraform/greeter-http/**`, `bin/tf-plan-check` or the workflow
  changes. Two plan jobs, `Terraform plan (stage)` and
  `Terraform plan (prod)`, plan the pull request head with the deployed
  release's code and `-lock=false`. A separate comment job writes one comment
  per pull request. A fork pull request gets a notice and no plan.
- **Runbook.** A section "Plan on pull request" in
  `docs/runbooks/adopt-terraform.md`: apply the shared root, set
  `AWS_PLAN_ROLE_ARN`, create the label, open a test pull request, and add
  the six required status checks to the ruleset `main-protection`.

## Capabilities

### New Capabilities

- `plan-on-pull-request`: the workflow, the `--pull-request` mode of the
  plan gate, the stateful-destroy guard and its label approval, the output
  rules for a public repository, the comment job, and the runbook section.

### Modified Capabilities

- `shared-iam-roles`: the shared root has a fifth role, `greeter-http-plan`,
  and the shared gate accepts a plan that creates it.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not touched, and no
  file under `lib/` changes. `greeter-infra-modules` is read at the pinned
  ref and not changed.
- New files: `.github/workflows/plan.yml`, the tests in `tasks.md` group 1,
  the fixtures they need.
- Changed files: `infra/terraform/shared/{main,variables,outputs}.tf`,
  `infra/terraform/shared/shared.tfvars`,
  `infra/terraform/shared/policies/README.md`, `bin/tf-plan-check`,
  `docs/runbooks/adopt-terraform.md`.
- Not changed: `cd.yml`, `drift.yml`, the `--release` and `--shared`
  behaviour for existing plans, `policies/drift.json`, the service root.
- AWS changes the user makes: apply the shared root (creates one role and
  one inline policy). Nothing else in AWS changes.
- GitHub settings the user makes: one repository variable, one label, one
  ruleset update.

## Non-goals

- No apply from a pull request. The plan role cannot write, and no plan file
  leaves the runner.
- No plan of `infra/terraform/shared` on pull requests. The shared root is
  still planned and gated by hand from `main`.
- No change to CD, to drift detection, or to the release-mode gate.
- No binding of the approval label to one plan digest. The digest is shown so
  a reviewer can compare; see design.md, risks.
- No plan for fork pull requests, and no `pull_request_target`.
- No change to the HTTP or CLI contract, and no change to `greeter-core`.
