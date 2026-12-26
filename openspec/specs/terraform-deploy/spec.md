# terraform-deploy Specification

## Purpose
How CD deploys, restores and smoke-tests stage and prod with Terraform, and the
release-mode plan gate that decides which planned changes CD may apply.

## Requirements

### Requirement: CD deploys each environment by applying a saved plan

`cd.yml` SHALL deploy stage and prod by `terraform apply` of a plan the same job
saved, from `infra/terraform/greeter-http` at the release commit, with the
release's Lambda zip, `<env>.tfvars`, `backend/<env>.hcl`, `-var release_tag`
and `-var root_ref` (the commit). No CD job SHALL call `sam` or CloudFormation.
Each job that assumes a CD role SHALL declare its GitHub environment and read
the role ARN from that environment's variable.

#### Scenario: A deploy job applies the plan it gated

- **WHEN** the `deploy-stage` and `deploy-prod` jobs of `.github/workflows/cd.yml` are read
- **THEN** each checks out main with no `ref` for the tools and `${{ needs.resolve.outputs.sha }}` into `release/`, both with `persist-credentials: false`, then, in this order: runs `bin/package-lambda` for the release tag into `$GITHUB_WORKSPACE/tmp/lambda-release.zip`, inits `release/infra/terraform/greeter-http` with `-backend-config=backend/<env>.hcl` and `-lockfile=readonly`, plans with `-var-file=<env>.tfvars`, that `lambda_zip`, `release_tag`, `root_ref` and `-out`, gates the plan JSON with `bin/tf-plan-check --release`, and applies that saved plan file

#### Scenario: No CD job calls SAM or CloudFormation

- **WHEN** `.github/workflows/cd.yml` is read
- **THEN** no step uses `aws-actions/setup-sam`, no `run` calls `sam`, `aws cloudformation` or `infra/rollback.sh`, and no step reads `vars.STAGE_STACK_NAME` or `vars.PROD_STACK_NAME`

#### Scenario: Each job that assumes a CD role declares its environment

- **WHEN** every job of `.github/workflows/cd.yml` with an `aws-actions/configure-aws-credentials` step is read
- **THEN** the jobs are exactly `deploy-stage` and `restore-stage` with `environment: stage` and `deploy-prod` with `environment: prod`, each has `id-token: write` and `contents: read` only, and each step's `role-to-assume` is `${{ vars.AWS_DEPLOY_ROLE_ARN }}`

#### Scenario: Release values reach the shell only through env

- **WHEN** the deploy, restore and smoke steps of `.github/workflows/cd.yml` are read
- **THEN** the tag, the commit and the API URL are passed through `env:` entries, and no `run` body contains a `${{` expression

#### Scenario: The root records the release it applied

- **WHEN** the root is planned under the mock provider with `release_tag` `v0.5.33` and a 40-character `root_ref`
- **THEN** the plan succeeds and the outputs `release_tag` and `root_ref` equal those values, and a plan with `release_tag` `0.5.33` or a `root_ref` that is not 40 lowercase hex characters fails on that variable's validation

#### Scenario: The runbook gives the order to turn CD on

- **WHEN** the "Deploy and roll back with Terraform" section of `docs/runbooks/adopt-terraform.md` is read
- **THEN** its numbered steps are, in order: merge, set `AWS_DEPLOY_ROLE_ARN` on the `stage` and `prod` environments with `gh variable set` from the `cd_stage_role_arn` and `cd_prod_role_arn` outputs and delete the repository variable, turn on release immutability, enable CD and release, and each step has a "Check" line and an "If it fails" line

### Requirement: The smoke checks, k6 and ZAP use the Terraform API endpoint

The API URL that the smoke checks, k6 and ZAP use SHALL be
`terraform output -raw api_endpoint` of the environment, read after the apply,
and SHALL equal the `execute-api` URL of the environment's inventory API id. It
SHALL NOT come from CloudFormation.
`deploy-stage` SHALL expose the stage URL as its job output `api_url`. The
acceptance gate is given no URL.

#### Scenario: Each smoke step reads the Terraform output

- **WHEN** the smoke steps of `deploy-stage`, `restore-stage` and `deploy-prod` are read
- **THEN** each runs `terraform output -raw api_endpoint` against the environment's root after the apply, fails unless the value is exactly `https://<api id>.execute-api.eu-west-2.amazonaws.com` with the API id of `infra/terraform/inventory/greeter-http-<env>.json` in the main checkout, sets `GREETER_BASE_URL` to it and runs `bin/smoke`

#### Scenario: k6 and ZAP get the stage URL from deploy-stage

- **WHEN** the `k6` and `zap` jobs are read
- **THEN** both take the URL only from `needs.deploy-stage.outputs.api_url`, through `env:`, and neither runs `terraform` or `aws`

#### Scenario: The gate is not given a URL

- **WHEN** the `gate` job is read
- **THEN** its `with:` has no URL or host input

### Requirement: Release mode of the plan gate allows only release-safe changes

`bin/tf-plan-check --release` SHALL pass an `aws_lambda_function` update only when each known change is to `source_code_hash`, `filename` or a computed attribute and each unknown one is computed, and the table update that is exactly `deletion_protection_enabled` `false` to `true`. Any other change SHALL exit 1; a function line ends `: settings change only through apply on merge (runbook)`. It SHALL print no plan value. CD SHALL show its output in the job summary and apply only after exit 0.

#### Scenario: A code release passes and is listed

- **WHEN** the gate reads a plan whose only change updates the function's `source_code_hash` and `filename`
- **THEN** it exits 0, prints `plan-check: import 0, add 0, change 1, destroy 0`, and prints the function's address with `update`, `filename` and `source_code_hash`

#### Scenario: Unknown computed attributes of a code update pass

- **WHEN** the plan updates the function's `source_code_hash` and `filename` and marks `arn`, `invoke_arn`, `last_modified`, `qualified_arn`, `qualified_invoke_arn`, `response_streaming_invoke_arn`, `signing_job_arn`, `signing_profile_version_arn`, `source_code_size`, `version` and `code_sha256` as known after apply
- **THEN** it exits 0 and lists the function with `update`, `filename` and `source_code_hash`

#### Scenario: A known change of a computed attribute passes

- **WHEN** the plan updates the function's `source_code_hash`, `filename`, `source_code_size` and `code_sha256` with known values
- **THEN** it exits 0 and lists the function with `update` and those four attribute names

#### Scenario: Turning deletion protection on passes

- **WHEN** the plan's only change updates the table's `deletion_protection_enabled` from `false` to `true`
- **THEN** it exits 0 and lists the table with `update deletion_protection_enabled`

#### Scenario: A change the CD role can't apply fails

- **WHEN** the plan also updates an alarm's `threshold` and creates an `aws_sns_topic_subscription`
- **THEN** it exits 1, and stderr has one line per resource naming its address, its action and attribute names, and the hint `apply from main first (runbook)`

#### Scenario: A delete, replace or import fails

- **WHEN** the plan deletes a resource, replaces a resource, or imports a resource
- **THEN** it exits 1 and names each such resource with `delete`, `replace` and the attributes that force it, or `import`

#### Scenario: A function setting change fails

- **WHEN** the plan updates the function's `source_code_hash` together with `memory_size`, `timeout`, `environment` or `layers`
- **THEN** it exits 1, and the function's stderr line holds its address, `update` and the names of those settings but not `source_code_hash`, and ends with `: settings change only through apply on merge (runbook)`

#### Scenario: An unknown function setting fails

- **WHEN** the plan marks the function's `layers` as known after apply
- **THEN** it exits 1 and the function's stderr line names `layers (known after apply)` and ends with `: settings change only through apply on merge (runbook)`

#### Scenario: A function role change fails

- **WHEN** the plan updates the `aws_lambda_function`'s `role`
- **THEN** it exits 1 and names the function with `role`, and the line ends with `: settings change only through apply on merge (runbook)`

#### Scenario: Any other table change fails

- **WHEN** the plan updates the table's `deletion_protection_enabled` from `true` to `false`, or any other table attribute such as `billing_mode`
- **THEN** it exits 1 and names the table with the attribute

#### Scenario: The gate prints no plan value

- **WHEN** the plan changes an environment variable and an alarm description whose values are marker strings
- **THEN** no marker string appears on stdout or stderr

#### Scenario: CD writes the gate's output to the job summary before applying

- **WHEN** the deploy and restore jobs of `.github/workflows/cd.yml` are read
- **THEN** the step that runs `bin/tf-plan-check --release` appends its output to `$GITHUB_STEP_SUMMARY` with `pipefail` set, has no `continue-on-error`, and comes before the apply step

### Requirement: The plan gate summary fence is longer than any backtick run

Each step "Gate the plan (release mode)" of `cd.yml` SHALL write the gate's stdout with `tee` to a file under `$GITHUB_WORKSPACE/tmp`, then write the heading, a fence, that file and the closing fence to the job summary. The fence SHALL be longer than any backtick run in the text and at least three backticks. It SHALL be written also when the gate fails, and the step SHALL exit with the gate's code.

#### Scenario: Gate text without backticks gets a three-backtick fence

- **WHEN** each of the three steps runs with a `bin/tf-plan-check` that exits 0 and prints text without a backtick
- **THEN** the summary is the step's heading, a line of exactly three backticks followed by `text`, the text, and a line of exactly three backticks, the same block as before this change, the step exits 0, and the text also reached the step's output

#### Scenario: A backtick run in the gate text gets a longer fence

- **WHEN** each of the three steps runs with a `bin/tf-plan-check` that exits 0 and prints the address `module.api.aws_cloudwatch_log_group.this["a```b"]`
- **THEN** the summary holds one fenced block whose fence is four backticks, the whole address is inside the block, and the summary has no other fence line

#### Scenario: A refused plan still writes the complete block

- **WHEN** each of the three steps runs with a `bin/tf-plan-check` that exits 1 and prints an address with a run of three backticks
- **THEN** the summary holds the heading, an opening fence of four backticks, the whole text and a closing fence of four backticks, and the step exits 1
