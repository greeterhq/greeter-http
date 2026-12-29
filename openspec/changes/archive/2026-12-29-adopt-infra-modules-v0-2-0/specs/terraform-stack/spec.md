## MODIFIED Requirements

### Requirement: The Terraform root composes the four modules for one environment

`infra/terraform/greeter-http` SHALL compose the modules `kms-key`,
`dynamodb-counter`, `lambda-http-api` and `observability` from
`git::https://github.com/greeterhq/greeter-infra-modules.git//modules/<name>?ref=${local.module_ref}`,
where the one local `module_ref` is the v0.2.0 commit `6377b585b18405b632073899bdedde424a66c958`,
for one environment, set by `stage.tfvars` or `prod.tfvars`. It SHALL require
Terraform `~> 1.17` and the modules' provider ranges, and commit
`.terraform.lock.hcl`.

#### Scenario: Modules are pinned to the v0.1.0 commit

- **WHEN** the root's `.tf` files are read
- **THEN** there are exactly four module blocks, for `kms-key`, `dynamodb-counter`, `lambda-http-api` and `observability`, each source is the greeter-infra-modules git URL of its module ending in `?ref=${local.module_ref}` and holds no other `ref`, and, with comments ignored, there is exactly one assignment of `module_ref`, in a `locals` block, whose value is the string literal `6377b585b18405b632073899bdedde424a66c958`

#### Scenario: Terraform and provider versions are constrained

- **WHEN** the root's `terraform` block is read
- **THEN** `required_version` is `~> 1.17`, `hashicorp/aws` is `>= 6.0, < 7.0` and `hashicorp/archive` is `>= 2.4, < 3.0`

#### Scenario: The lock file covers both platforms

- **WHEN** `.terraform.lock.hcl` is read
- **THEN** it locks `hashicorp/aws` and `hashicorp/archive` at versions inside the constraints, each with at least two `h1:` hashes, and `bin/tf-check` and the CI job run `terraform init` with `-lockfile=readonly`

#### Scenario: Each tfvars file selects one environment

- **WHEN** `stage.tfvars` and `prod.tfvars` are planned under the mock provider
- **THEN** each plan succeeds, `environment` is `stage` or `prod` respectively, and every name output by the modules contains `greeter-http-<environment>` and never the other environment's name
