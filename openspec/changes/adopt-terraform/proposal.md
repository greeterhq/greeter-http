# Proposal

## Why

Wave 2 Card 7 moves greeter-http from SAM to Terraform. Release v0.5.32
(change `retain-stack-resources`) makes deleting the `greeter-http-stage` and
`greeter-http-prod` stacks keep every resource. After each stack is deleted,
Terraform has to adopt the live resources as they are: nothing created,
nothing destroyed, no outage and no data lost. This change adds the Terraform
root that adopts them and the tools that check each cutover step.

## What Changes

- New Terraform root `infra/terraform/greeter-http`. It composes the
  greeter-infra-modules v0.1.0 modules `kms-key`, `dynamodb-counter`,
  `lambda-http-api` and `observability` for one environment. The environment
  is chosen with `stage.tfvars` or `prod.tfvars`. It pins Terraform `~> 1.17`
  and the modules' provider ranges, and commits a `.terraform.lock.hcl`.
- An S3 backend with the partial configs `backend/stage.hcl` and
  `backend/prod.hcl`, using S3 lock files and no DynamoDB lock table.
- One import block per live resource: 33 per environment. Every module input
  is set to the live value recorded in `infra/terraform/inventory/`.
- New scripts:
  - `bin/tf-plan-check`: the plan gate.
  - `bin/package-lambda`: builds the function zip from a release artifact.
  - `bin/data-snapshot` and `bin/data-compare`: check that no data was lost.
  - `bin/availability-watch`: records availability during a cutover.
  - `bin/tf-check`: the local Terraform checks.
- A new CI job "Terraform" that runs `bin/tf-check` without AWS credentials.
- ADR `docs/adr/0004-terraform-replaces-sam.md` and the runbook
  `docs/runbooks/adopt-terraform.md`.

## Capabilities

### New Capabilities

- `terraform-stack`: the Terraform root, its state, its adoption of the live
  resources by import, the live values of its inputs and its local checks.
- `terraform-cutover`: the tools and documents used to cut one environment
  over from SAM to Terraform: the plan gate, the Lambda package, the data
  check, the availability watch, the ADR and the runbook.

### Modified Capabilities

None.

## Non-goals

- Changing CD. `cd.yml` keeps deploying with SAM until the next change,
  `deploy-with-terraform`.
- The shared IAM resources in `infra/terraform/inventory/shared.json` (the CD
  role, the SLO report role and the GitHub OIDC provider). The S3 disposition
  in `retain-stack-resources` places "the shared roles are applied" in
  `deploy-with-terraform`.
- Turning on table deletion protection or narrowing the CD policy. Both belong
  to `deploy-with-terraform` (T4, T5 in `retain-stack-resources` S2).
- Changing any module in greeter-infra-modules. If adoption needs a module
  change, the work stops.
- Running `terraform plan`, `apply` or any command that reaches AWS. The user
  runs the cutover.
- Changing the release version.

## Impact

- Repos: greeter-http only. greeter-infra-modules is read at tag v0.1.0
  (commit `2ea83eaebbbd528d61875803761bb2b8db5983e8`) and not changed.
  greeter-core is not affected.
- New files under `infra/terraform/greeter-http/`, `bin/`, `spec/`,
  `docs/adr/` and `docs/runbooks/`. A new job in `.github/workflows/ci.yml`.
  `infra/template.yaml` and `cd.yml` do not change.
- Dependencies: Terraform 1.17, the `hashicorp/aws` 6.x and `hashicorp/archive`
  2.x providers, tflint and checkov in CI. No new gem is planned.
- After the cutover, the Terraform state (an S3 object) holds the function's
  environment variables and the resource ids.
