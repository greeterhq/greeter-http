# Proposal

## Why

Wave 2 Card 7, the change after `deploy-with-terraform`. Stage and prod are
managed by `infra/terraform/greeter-http`, and CD applies only a gated plan of
the function. Nothing tells us when the live resources stop matching the
state, for example after a console edit or a half-failed apply, and nothing
checks that each table's deletion protection stays on. A nightly read-only
plan of both environments finds that drift before the next release plan does.

## What Changes

- A new role `greeter-http-drift` in `infra/terraform/shared`, built with the
  same pinned `github-oidc-role` module as the other three roles, with the
  policy file `policies/drift.json`. The policy only reads: the read actions of
  both CD policies on both environments' resources, `cloudwatch:DescribeAlarms`
  on `alarm:*` exactly as the CD policies have it, and the two service state
  objects. It has no write, no lock file, no delete, no `iam:PassRole` and no
  access to `greeter-http/shared.tfstate`. It trusts only the main branch,
  with the immutable subject the SLO report role uses. Its ARN is the output
  `drift_role_arn`.
- Plan-time validations of `drift_policy_file` in the shared root fail a plan
  whose drift policy holds a write action, `iam:PassRole`, a wildcard action,
  `NotAction` or `NotResource`, or `Resource "*"` outside the T4 list.
- A workflow `.github/workflows/drift.yml`, nightly and on demand, from `main`
  only. For each of stage and prod it reads `release_tag` and `root_ref` from
  state, packages that release with `bin/package-lambda` to the path CD uses,
  plans the release's root with `-lock=false -detailed-exitcode` and the same
  `-var` flags as CD, fails on an error or any change, and writes the changed
  addresses and the `Plan:` line to the job summary in a fenced block. It then
  fails unless the environment's table has `DeletionProtectionEnabled` true.
- `bin/tf-plan-check --shared` also accepts a plan that only creates the drift
  role and its inline policy (`import 0, add 2, change 0, destroy 0`).
- Deletion protection goes on for both tables. The user turns it on once with
  `aws dynamodb update-table --deletion-protection-enabled`, from the runbook;
  both `infra/terraform/greeter-http` tfvars files set
  `table_deletion_protection = true`; and release v0.5.34 ships that value
  with no table change in its plan (design.md D6).
- The runbook gets "Turn on drift detection".

## Capabilities

### New Capabilities

- `drift-detection`: the nightly drift workflow, what it plans and checks, how
  it reports drift, and the runbook that turns it on.

### Modified Capabilities

- `shared-iam-roles`: "The shared root adopts the GitHub OIDC roles by import"
  composes a fourth role, `drift_role`, with no import block, and its shared
  gate accepts the plan that only creates that role. A new requirement pins the
  drift role's read-only policy and its trust.
- `terraform-stack`: "Every module input reproduces the live value" pins
  deletion protection `true` instead of `false`.

## Non-goals

- Fixing drift automatically. The workflow reports; the user fixes.
- Giving any CD role `dynamodb:UpdateTable`, or applying the service root
  locally (design.md D6).
- Changing `cd.yml`, the CD roles or their policies, the SLO report role, or
  the service root `infra/terraform/greeter-http` other than the
  `table_deletion_protection` value in its two tfvars files.
- Running `terraform plan`, `apply` or any command that reaches AWS. The user
  applies the shared root from the runbook.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change). greeter-infra-modules is read at v0.1.0, unchanged.
- Changed: `infra/terraform/shared` (`main.tf`, `variables.tf`,
  `outputs.tf`, `shared.tfvars`, `policies/drift.json`, `policies/README.md`),
  `infra/terraform/greeter-http/stage.tfvars` and `prod.tfvars`,
  `bin/tf-plan-check`, the new `.github/workflows/drift.yml`,
  `docs/runbooks/adopt-terraform.md`, and the specs and Terraform tests that
  check them.
- AWS (changed by the user): one new IAM role and its inline policy (shared
  apply), and deletion protection on both tables (`update-table`).
- GitHub settings the user changes: the repository variable
  `AWS_DRIFT_ROLE_ARN`.
- The drift role reuses the CD policies' `CloudWatchDescribeAlarms` statement
  (archived change `read-composite-alarms`, applied on main at `83a93a3`).
