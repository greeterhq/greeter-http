# Proposal

## Why

Wave 2 Card 7, change 1 of 3. Stage and prod are now managed by the Terraform
root `infra/terraform/greeter-http`. The two IAM roles that GitHub Actions
assumes, `greeter-http-cd-deploy` and `greeter-http-slo-report`, are still
managed by hand, outside any code. The CD role's policy grants what `sam deploy`
needed, including delete actions, and none of what a Terraform deploy needs to
read state. One CD role also trusts both environments, so a stage job can
reach prod. The next change (`deploy-with-terraform`) cannot switch CD to
Terraform until a CD role can run a Terraform deploy, so this change adopts
the roles into code first and gives each environment its own CD role with a
Terraform deploy policy.

## What Changes

- New Terraform root `infra/terraform/shared`, with state at key
  `greeter-http/shared.tfstate` in `greeterhq-tfstate-757721680185-eu-west-2`.
  It composes the greeter-infra-modules v0.1.0 `github-oidc-role` module three
  times: `cd_prod_role`, `cd_stage_role` and `slo_report_role`.
- One CD role per environment (decision S6):
  - `greeter-http-cd-deploy` is imported and becomes the prod role. Its trust
    has exactly one subject,
    `repo:greeterhq@343557488/greeter-http@1411751625:environment:prod`.
  - `greeter-http-cd-stage` is created with the same module. Its trust has
    exactly the `:environment:stage` subject.
- Each CD role gets a Terraform deploy policy for `infra/terraform/greeter-http`
  in its own environment, `policies/cd-deploy-prod.json` and
  `policies/cd-deploy-stage.json`:
  - read and refresh of that environment's resources;
  - Lambda code and configuration updates of that environment's function;
  - only that environment's state object `greeter-http/<env>.tfstate` and its
    `.tflock`, and no access to `greeter-http/shared.tfstate`;
  - `Resource "*"` only for actions with no resource-level scope (T4);
  - `iam:PassRole` only for that environment's function role, with
    `iam:PassedToService` `lambda.amazonaws.com`, and no canary role (T5,
    decision S7);
  - no delete actions but its own lock file (decision S2 of
    `retain-stack-resources`).
- The SLO report role is adopted unchanged.
- `bin/tf-plan-check --shared`: a plan gate for the shared root. It passes only
  on `import 4, add 2, change 2, destroy 0`: the four live resources imported,
  the stage role and its policy created, and only the prod role's trust and
  policy updated.
- `bin/tf-check` also checks `infra/terraform/shared`.
- Policy files move to `infra/terraform/shared/policies/`. `trust.json` and
  `infra/slo-report-trust-policy.json` are removed, because the module builds
  each trust policy from subjects in `shared.tfvars`.
- The runbook `docs/runbooks/adopt-terraform.md` gets the steps the user runs:
  a rehearsal plan, a review, then the apply of the shared root from main.

## Capabilities

### New Capabilities

- `shared-iam-roles`: the Terraform root that owns the GitHub OIDC roles of
  greeter-http, how it adopts them, and each CD role's Terraform deploy policy.

### Modified Capabilities

- `slo-iam-policies`: all four requirements name the old policy files and the
  old CD statements. They now name the files under
  `infra/terraform/shared/policies/`, one CD policy per environment, and the
  module-built trust.
- `terraform-stack`: "Local Terraform checks run without AWS" also covers
  `infra/terraform/shared`.
- `live-docs-traceability`: "Every requirement has a tagged test" no longer
  asks for a tagged test of a requirement that an active change removes, such
  as the slo-iam-policies requirement this change removes.

## Non-goals

- Changing CD, rollback or packaging. That is change 2, `deploy-with-terraform`,
  which also adds the drift role and the nightly drift workflow.
- Removing SAM, `infra/template.yaml` or `infra/rollback.sh`. That is change 3,
  `remove-sam`.
- Turning on table deletion protection. That is change 2 (requirement 8); the
  user applies it from main, and no CD role gets `dynamodb:UpdateTable`.
- Managing the GitHub OIDC provider. The module trusts the existing provider and
  never creates it.
- Changing the SLO report role in any way.
- Running `terraform plan`, `apply` or any command that reaches AWS. The user
  applies the shared root.
- Changing the release version.

## Impact

- Repos: greeter-http only. greeter-infra-modules is read at v0.1.0 (commit
  `2ea83eaebbbd528d61875803761bb2b8db5983e8`). greeter-core is not affected.
- New: `infra/terraform/shared/` (root, tfvars, backend file, imports, policies,
  tests, lock file).
- Changed: `bin/tf-plan-check`, `bin/tf-check`, the slo-iam specs,
  `docs/runbooks/adopt-terraform.md`, `infra/cd-deploy-policy.md` and
  `infra/slo-report-role.md` (moved beside the policies).
- Removed: `trust.json`, `infra/slo-report-trust-policy.json` and
  `infra/cd-deploy-policy.json` (replaced by the two per-environment policies);
  `infra/slo-report-policy.json` is moved.
- New AWS resources after the user's apply: `greeter-http-cd-stage` and its
  inline policy. Nothing is deleted.
- **BREAKING for CD until change 2:** after the user applies the shared root,
  no CD role can run `sam deploy`, and `greeter-http-cd-deploy` no longer
  trusts the stage environment. Change 2 points the stage job at
  `greeter-http-cd-stage`. CD is already disabled
  (`retain-stack-resources` S3) and stays disabled until change 2 merges.
