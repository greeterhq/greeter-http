# Spec Delta

## MODIFIED Requirements

### Requirement: Local Terraform checks run without AWS

`bin/tf-check` SHALL run, for `infra/terraform/greeter-http` and then
`infra/terraform/shared`, `terraform fmt -check -recursive`,
`terraform init -backend=false`, `terraform validate`, tflint, checkov and
`terraform test` with the mock provider and `command = plan`, and stop at the
first failure. Every checkov skip SHALL state its reason. A CI job named
"Terraform" SHALL run it without AWS credentials, with every action pinned by
commit SHA.

#### Scenario: The checks run in order and stop at the first failure

- **WHEN** `bin/tf-check` runs with stubbed tools and one of them fails
- **THEN** the tools ran in the order fmt, init, validate, tflint, checkov, test for the service root and then for the shared root, up to the failing one, no later tool ran, and the script exits non-zero naming the failed check and its root

#### Scenario: All checks pass

- **WHEN** `bin/tf-check` runs with stubbed tools that all succeed
- **THEN** it exits 0 and every check ran against `infra/terraform/greeter-http` and against `infra/terraform/shared`

#### Scenario: Every checkov skip has a reason

- **WHEN** the `.tf` files of both roots are read
- **THEN** every `checkov:skip` comment has the form `checkov:skip=<ID>:<reason>` with a non-blank reason

#### Scenario: Terraform tests use only the mock provider

- **WHEN** the files in `infra/terraform/greeter-http/tests/` and `infra/terraform/shared/tests/` are read
- **THEN** each declares `mock_provider "aws"` and every `run` block sets `command = plan`

#### Scenario: Local Terraform files stay out of git

- **WHEN** `.gitignore` is read
- **THEN** it ignores `.terraform/`, `*.tfstate`, `*.tfstate.*`, `*.tfplan` and `crash.log`, and `git check-ignore` ignores neither root's `.terraform.lock.hcl` nor any file in either root's `tests/fixtures/`

#### Scenario: Tool versions are pinned

- **WHEN** both roots' `.tflint.hcl` and the "Terraform" CI job are read
- **THEN** each tflint aws ruleset has an exact `version`, the job installs Terraform at an exact `1.17.<patch>` version, tflint at an exact version and checkov at an exact version

#### Scenario: The CI job has no AWS access

- **WHEN** `.github/workflows/ci.yml` is read
- **THEN** the job named "Terraform" runs `bin/tf-check`, has `permissions: contents: read` only, no `id-token: write`, no AWS credentials action, no secret and no environment, and every `uses:` is pinned to a 40-character commit SHA with a version comment
