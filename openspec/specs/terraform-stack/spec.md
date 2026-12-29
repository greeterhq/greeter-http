# terraform-stack Specification

## Purpose
Defines the Terraform root that owns one greeter-http environment: which
modules it composes, where its state lives, how it adopts the live resources
left by the deleted SAM stack, and the checks it passes without AWS access.

## Requirements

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

### Requirement: State is kept in S3 with lock files

The root SHALL declare an empty `backend "s3"` block. `backend/stage.hcl` and
`backend/prod.hcl` SHALL set bucket `greeterhq-tfstate-757721680185-eu-west-2`,
keys `greeter-http/stage.tfstate` and `greeter-http/prod.tfstate`, region
`eu-west-2`, `encrypt = true` and `use_lockfile = true`. No DynamoDB lock table
SHALL be configured.

#### Scenario: Each environment has its own state key

- **WHEN** the backend block and both partial configs are read
- **THEN** the backend block sets no argument, both files set the same bucket, region `eu-west-2` and `encrypt = true`, and `stage.hcl` sets key `greeter-http/stage.tfstate` while `prod.hcl` sets key `greeter-http/prod.tfstate`

#### Scenario: Locking uses the S3 lock file

- **WHEN** both partial configs are read
- **THEN** each sets `use_lockfile = true` and neither sets `dynamodb_table`

### Requirement: Every live resource is adopted by exactly one import block

Every live resource of an environment in
`infra/terraform/inventory/greeter-http-<environment>.json` SHALL be the target
of exactly one import block, including resources CloudFormation does not list:
the route, the integration, the role policies and policy attachments, and the
S3 bucket configuration resources. Import ids SHALL come from the tfvars. No
other managed resource SHALL exist in the root.

#### Scenario: Import targets are exactly the module resources

- **WHEN** the root's import blocks are read
- **THEN** their `to` addresses are exactly the 33 resource addresses of the four modules (13 in `lambda-http-api`, 18 in `observability`, 1 each in `kms-key` and `dynamodb-counter`), each appearing once

#### Scenario: Every inventory resource has one import block with its live id

- **WHEN** the import ids are resolved from `stage.tfvars` and from `prod.tfvars`
- **THEN** each id equals the id recorded for that resource in the environment's inventory, and each of the 33 inventory resources is covered exactly once

#### Scenario: Import ids are not written in the configuration

- **WHEN** the root's import blocks are read
- **THEN** every `id` is a reference to a root variable and none is a string literal

#### Scenario: Unmanaged inventory entries are named

- **WHEN** the coverage check finds an inventory entry with no import block
- **THEN** it passes only for the fixed list of unmanaged entries (bucket ownership controls, bucket versioning, bucket policy, the topic's default access policy, and the Lambda function and layer that Synthetics owns for the canary), each recorded with its reason, and it fails naming any other entry

### Requirement: Every module input reproduces the live value

Every module input SHALL equal the live value in the environment's inventory, including names, tags, runtime, memory 256, timeout, layers, environment variables, log retention, the KMS key description, table settings, alarms, dashboard, canary and bucket, except deletion protection, which SHALL be `true` (detect-drift design.md D6). `alarm_email` SHALL be `""` because neither environment has a live subscription.

#### Scenario: Physical names match the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** the key, table, function, role, policy, API, log group, statement, topic, alarm, dashboard, bucket, canary role and canary names equal the environment's inventory values

#### Scenario: Function configuration matches the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** handler, runtime `ruby3.3`, memory 256, timeout 10, the layer ARNs, all seven environment variables and the managed policy ARNs equal the environment's inventory values

#### Scenario: Logs, table and API stage settings match the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** log retention is 14 days, deletion protection is `true`, the TTL attribute is `expires_at`, the throttle burst is 50, the throttle rate is 25 and the access log format equals the live stage's format

#### Scenario: Tags match the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** the function tags are `lambda:createdBy = SAM`, the API tags are `httpapi:createdBy = SAM` and the shared tags are empty

#### Scenario: No alarm email is subscribed

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** `alarm_email` is `""` and the environment's inventory lists no topic subscription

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

### Requirement: bin/tf-check verifies the plan policies

`bin/tf-check` SHALL run `conftest verify --policy policy/plan`, using the
`conftest` on `PATH`, before the Terraform checks, and fail with a fixed message
that names `brew install conftest` when conftest is missing. The `Terraform` CI
job SHALL run `bin/install-conftest` before `bin/tf-check` and before
`rspec --tag terraform`, so the verify runs there too, without AWS credentials.

#### Scenario: The verify runs first with the AWS variables removed

- **WHEN** `bin/tf-check` runs with a fake `conftest` on `PATH` that logs its arguments and its `AWS_*` variables, and with fake `terraform`, `tflint` and `checkov` that succeed
- **THEN** the first tool that runs is `conftest`, with the arguments `verify --policy` and the absolute path of `policy/plan` and no others, it sees no `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` or `AWS_PROFILE`, stdout has the line `tf-check: policy verify` before the first `tf-check: greeter-http fmt` line, and the script exits 0

#### Scenario: A missing conftest fails with a fixed message

- **WHEN** `bin/tf-check` runs with a `PATH` that has no `conftest`
- **THEN** it exits 1, stderr is exactly `tf-check: conftest is not installed; run: brew install conftest`, and no `terraform`, `tflint` or `checkov` ran

#### Scenario: A failed verify stops the checks

- **WHEN** the fake `conftest verify` exits 1
- **THEN** `bin/tf-check` exits 1, stderr is exactly `tf-check: policy verify failed`, and no `terraform`, `tflint` or `checkov` ran

#### Scenario: The CI job installs conftest before it runs the checks and the tagged specs

- **WHEN** the job named `Terraform` in `.github/workflows/ci.yml` is read
- **THEN** its step `Install conftest`, whose `run` body is exactly `bin/install-conftest` with no `uses`, `env` or `${{`, comes before the step that runs `bin/tf-check` and before the step that runs `rspec --tag terraform`, the job still has `permissions` `contents: read` only, no `id-token`, no AWS credentials action, no secret and no environment, and every `uses:` is still pinned to a 40-character commit SHA

### Requirement: bin/tf-check rejects forbidden Rego builtins

`bin/tf-check` SHALL fail when any file under `policy/` uses `http.send`,
`opa.runtime`, `net.lookup_ip_addr`, `trace` or `print`, found as text, comments
included, and SHALL name the file and the builtin on stderr.

#### Scenario: Each forbidden builtin fails the check

- **WHEN** `bin/tf-check` runs from a copy of the repository whose `policy/plan/x.rego`, in separate runs, calls `http.send({})`, reads `opa.runtime()`, calls `net.lookup_ip_addr("example.com")` calls `trace("m")` and calls `print("m")`, and in another run has the call in `policy/plan/lib/x_test.rego` and in another has it in a comment
- **THEN** each run exits 1, stderr is exactly `tf-check: policy/plan/<file> uses <builtin>`, with the path relative to the repository root and the builtin as spelled above, and none of `conftest`, `terraform`, `tflint` and `checkov` ran

#### Scenario: Whitespace does not hide a builtin

- **WHEN** a policy file holds `http . send(` or `opa.runtime ()` or `trace (` or `print (`
- **THEN** the run exits 1 naming the builtin

#### Scenario: Other text passes

- **WHEN** the policy files hold the words `traceable`, `stacktrace`, `data.trace` and `my_http_send`, the calls `sprintf("%s", [1])`, `printable(x)`, `my_print(x)` and `data.lib.print(x)`, and the policies of `policy/plan/`
- **THEN** the scan finds no forbidden builtin and the run continues to the Terraform checks

### Requirement: Terraform checks keep their data outside the roots

`bin/tf-check` SHALL set `TF_DATA_DIR` to the absolute path `<repo>/tmp/tf-check/<root>` for every `terraform` and `tflint` call for a root, where `<repo>` holds the script, and SHALL replace a `TF_DATA_DIR` from the caller. It SHALL exit 1 before it runs any tool when that directory resolves inside `infra/terraform`. `.gitignore` SHALL ignore `tmp/tf-check`.

#### Scenario: Each terraform and tflint call has its root's data directory

- **WHEN** `bin/tf-check` runs with stubbed tools that all succeed
- **THEN** every `terraform` and `tflint` call for `infra/terraform/greeter-http` saw `TF_DATA_DIR` equal to `<repo>/tmp/tf-check/greeter-http`, and every one for `infra/terraform/shared` saw `<repo>/tmp/tf-check/shared`

#### Scenario: A TF_DATA_DIR from the caller is replaced

- **WHEN** `bin/tf-check` runs with `TF_DATA_DIR` set to another directory in its environment and with stubbed tools that all succeed
- **THEN** no `terraform` or `tflint` call saw that directory, and each saw its own root's directory under `<repo>/tmp/tf-check/`

#### Scenario: A data directory that resolves inside a root is refused

- **WHEN** `bin/tf-check` runs from a copy of the repository in which `tmp/tf-check/greeter-http` is a symbolic link to `infra/terraform/greeter-http/.terraform`
- **THEN** it exits 1, stderr is exactly `tf-check: greeter-http data directory is inside infra/terraform`, and no tool ran

#### Scenario: The check data directories are ignored by git

- **WHEN** `git check-ignore` is asked about `tmp/tf-check/greeter-http/providers/x` and `tmp/tf-check/shared/modules/modules.json`
- **THEN** it reports both as ignored

### Requirement: Every taggable resource carries the Service and Environment tags

The root SHALL set the tags `Service = "greeter-http"` and `Environment = var.environment` once, as the AWS provider's `default_tags` from the local `default_tags`, so that every taggable resource of greeter-http carries both. `function_tags` and `api_tags` SHALL NOT hold either key. The shared root SHALL set no default tags.

#### Scenario: The default tags are Service and Environment

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** `local.default_tags` holds exactly `Service = "greeter-http"` and `Environment` equal to the file's environment, and neither key is in `function_tags` or `api_tags`

#### Scenario: The provider applies the default tags

- **WHEN** the root's `.tf` files are read
- **THEN** there is exactly one `provider "aws"` block, and it has exactly one `default_tags` block, whose `tags` is `local.default_tags`

#### Scenario: The shared root sets no default tags

- **WHEN** the `.tf` files of `infra/terraform/shared` are read
- **THEN** no `provider` block has a `default_tags` block
