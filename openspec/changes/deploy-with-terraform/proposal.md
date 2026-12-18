# Proposal

## Why

Wave 2 Card 7, change 2 of 3. Stage and prod are managed by the Terraform root
`infra/terraform/greeter-http`, and each environment has its own CD role
(`adopt-shared-roles`). But `cd.yml` still deploys with `sam deploy` and reads
the API URL from CloudFormation, which no longer owns anything, and neither CD
role can call SAM or CloudFormation. CD stays disabled until it deploys with
Terraform. The release job also still builds with SAM.

## What Changes

- `cd.yml` deploys stage and prod by `terraform apply` of a saved plan of
  `infra/terraform/greeter-http`, checked out at the release commit, with the
  release's Lambda zip, the environment's tfvars and backend file, and
  `-var release_tag` and `-var root_ref`. No CD job calls `sam` or
  CloudFormation. Each job that assumes a CD role declares its GitHub
  environment and reads `vars.AWS_DEPLOY_ROLE_ARN` from that environment.
- The root gains the variables `release_tag` and `root_ref`, each also an
  output.
- k6, ZAP and the smoke checks get the API URL from
  `terraform output -raw api_endpoint`. The acceptance gate keeps reading the
  stage URL from the suite's committed configuration.
- `bin/tf-plan-check --release`: a gate for CD plans. It passes only what a CD
  role can apply: an update of the function that leaves its `role` alone, and
  `deletion_protection_enabled` going from false to true on the table (kept
  for `detect-drift`, whose local apply uses it). Every other change fails with
  a hint to apply it from main first. The passing changes are listed in the job
  summary.
- Restore stage applies the last good release's zip with Terraform, with the
  root at the failed release's commit.
- `bin/package-lambda` accepts both release forms: the new
  `greeter-http-<tag>.zip` and the older tarball with `.aws-sam/build`.
- **BREAKING (release assets):** the CI release job builds
  `greeter-http-<tag>.zip` and its `.sha256` without SAM (production gems
  only, vendored on the Linux runner), keeps the test-gem checks, checks the
  built zip's layout, and attaches `openapi.yaml` and `openapi.yaml.sha256` as
  their own assets. It creates the release as a draft, attaches all four files,
  then publishes it, so the release works with release immutability. It no
  longer publishes the SAM tarball.
- The runbook gets "Deploy and roll back with Terraform", and "Adopt the shared
  roles" step 1 now expects the `main` branch policy only.

## Capabilities

### New Capabilities

- `terraform-deploy`: how CD deploys, restores and smoke-tests an environment
  with Terraform, and the release-mode plan gate.
- `release-artifact`: the Lambda zip the release job builds and publishes.

### Modified Capabilities

- `acceptance-gated-release`: "A failed gate restores dev to the last recorded
  release" restores with Terraform and either artifact form.
- `slo-load-gate`: "A k6 job gates promotion to prod" takes the URL from the
  Terraform output.
- `api-description`: the test-gem check covers the zip, and `openapi.yaml` is
  its own release asset.
- `terraform-cutover`: `bin/package-lambda` reads the zip or the tarball.
- `pact-provider-verification`: "Broker records stage and prod deployments"
  no longer expects a roll-back when the prod smoke fails.

## Non-goals

- Turning on table deletion protection. It moves to the later change
  `detect-drift`, which applies it from main with the release-mode gate. Both
  tfvars files keep `false` here.
- The drift role, the nightly drift workflow and the shared-gate change. That
  is the later change `detect-drift`.
- Removing SAM: `infra/template.yaml`, cfn-lint in `bin/security-scan`,
  `bin/iam-check`, `infra/rollback.sh` and `perf/cloudwatch_init_duration.rb`
  stay until change 3, `remove-sam`. CD stops calling `infra/rollback.sh`.
- Changing either CD role or its policy. The roles are applied and stay as they
  are.
- Giving CD `dynamodb:UpdateTable` or any write beyond the Lambda function.
- Changing the acceptance gate's target, or the HTTP contract.
- Running `terraform plan`, `apply` or any command that reaches AWS. The user
  runs those steps from the runbook.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change). greeter-infra-modules is read at v0.1.0, unchanged.
- Changed: `.github/workflows/cd.yml`, the `release` job of
  `.github/workflows/ci.yml`, `bin/tf-plan-check`, `bin/package-lambda`,
  `infra/terraform/greeter-http` (variables and outputs),
  `docs/runbooks/adopt-terraform.md`, `docs/observability.md` (Rollback),
  `README.md` (Deploying and the release), and the specs and Terraform tests
  that check them.
- GitHub settings the user changes: `AWS_DEPLOY_ROLE_ARN` on the `stage` and
  `prod` environments.
- Releases from this change on have no SAM tarball. Consumers that unpacked it
  use the zip or the `openapi.yaml` asset.
