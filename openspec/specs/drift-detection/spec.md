# drift-detection Specification

## Purpose
Finds drift between stage and prod and their Terraform state every night, with
a read-only role, and checks that each greeting table keeps deletion protection
on, so a console edit or a half-failed apply is reported before the next
release plan meets it.

## Requirements

### Requirement: A nightly workflow plans each environment with the drift role

`.github/workflows/drift.yml` SHALL run on a nightly schedule and on
`workflow_dispatch`, only for `refs/heads/main`, with `id-token: write` and
`contents: read` only, and assume `vars.AWS_DRIFT_ROLE_ARN`. For stage and for
prod it SHALL read `release_tag` and `root_ref` from state, package that
release as CD does, and plan the release's root with `-lock=false` and
`-detailed-exitcode`.

#### Scenario: Triggers, ref and permissions

- **WHEN** `.github/workflows/drift.yml` is read
- **THEN** its triggers are exactly `schedule` (one cron entry) and `workflow_dispatch`, the top-level `permissions` is `{}`, the drift job has `if: github.ref == 'refs/heads/main'`, `permissions` exactly `id-token: write` and `contents: read`, no `environment`, and its credentials step's `role-to-assume` is `${{ vars.AWS_DRIFT_ROLE_ARN }}`

#### Scenario: A missing drift role ARN fails before credentials

- **WHEN** the step before the credentials step runs with `AWS_DRIFT_ROLE_ARN` empty in its env (from `${{ vars.AWS_DRIFT_ROLE_ARN }}`)
- **THEN** it fails with a fixed `::error::` message, and it comes before `aws-actions/configure-aws-credentials` in the job

#### Scenario: Each environment is planned as CD plans it

- **WHEN** the drift job is read
- **THEN** it runs once each for `stage` and `prod` with `fail-fast: false`, and in this order: inits with `-backend-config=backend/<env>.hcl` and `-lockfile=readonly`, reads `release_tag` and `root_ref` with `terraform output -raw`, checks out `root_ref` into `release/` with `persist-credentials: false`, runs `bin/package-lambda` for `release_tag` into `$GITHUB_WORKSPACE/tmp/lambda-release.zip`, inits `release/infra/terraform/greeter-http` the same way, and plans it with `-lock=false`, `-detailed-exitcode`, `-var-file=<env>.tfvars` and the `lambda_zip`, `release_tag` and `root_ref` values CD passes

#### Scenario: Values from state are checked before use

- **WHEN** the step that reads the outputs runs with a `release_tag` that is not `v<major>.<minor>.<patch>`, a `root_ref` that is not 40 lowercase hex characters, or a `root_ref` that is not an ancestor of `main`
- **THEN** it fails with a fixed `::error::` message that holds neither value, before the release checkout, `bin/package-lambda` or the plan runs

#### Scenario: Values reach the shell only through env

- **WHEN** every step of the drift job is read
- **THEN** no `run` body contains a `${{` expression, and every action is pinned by a 40-character commit SHA with a version comment

### Requirement: Drift fails the job and is summarised without values

The plan step SHALL fail the job when `terraform plan` exits 1 (error) or 2
(changes). Its stdout and stderr SHALL go only to `tmp/drift-<env>.txt`; on
exit 1 only the lines starting with `Error:` reach the log. The job summary
SHALL get, in a fenced code block, the environment, the address of each
resource the plan would change and the plan's `Plan:` line.

#### Scenario: No change passes

- **WHEN** the plan step runs with a `terraform` that exits 0
- **THEN** the step succeeds and the summary says the environment has no drift

#### Scenario: A change fails and is listed

- **WHEN** the plan step runs with a `terraform` that exits 2 and prints `# module.api.aws_lambda_function.this will be updated in-place` and `Plan: 0 to add, 1 to change, 0 to destroy.`
- **THEN** the step fails, and the summary has a fenced block holding `module.api.aws_lambda_function.this` and that `Plan:` line

#### Scenario: A plan error fails

- **WHEN** the plan step runs with a `terraform` that exits 1 and writes an `Error: ...` line followed by detail lines to stdout and stderr
- **THEN** both streams went to `tmp/drift-<env>.txt`, the step's log holds only the lines that start with `Error:` and none of the detail lines, the step fails, and the summary says the plan failed

#### Scenario: No plan value reaches the log or the summary

- **WHEN** the plan step runs with a `terraform` that prints a marker value in an attribute line
- **THEN** the marker appears neither in the step's output nor in the summary

### Requirement: Each table must have deletion protection on

After the plan, the drift job SHALL read the environment's table name from
`terraform output -raw table_name` and fail with a fixed `::error::` message
unless `aws dynamodb describe-table` reports `DeletionProtectionEnabled` true.
The check SHALL run even when the plan found drift.

#### Scenario: Protection on passes

- **WHEN** the protection step runs with an `aws` that reports `True`
- **THEN** the step succeeds

#### Scenario: Protection off fails

- **WHEN** the protection step runs with an `aws` that reports `False`
- **THEN** the step fails with a fixed `::error::` message naming the environment

#### Scenario: The check runs after drift

- **WHEN** the protection step is read
- **THEN** its `if` lets it run after a failed plan step, but not when the init or output step failed or the run was cancelled

### Requirement: The runbook turns on drift detection

`docs/runbooks/adopt-terraform.md` SHALL have a section "Turn on drift
detection" whose numbered steps, each with a "Check" line and an "If it fails"
line and every file under `tmp/`, set up the drift role, turn deletion
protection on with `aws dynamodb update-table`, release v0.5.34, set
`AWS_DRIFT_ROLE_ARN` and run `drift.yml` by hand, and say what to do when it
reports drift.

#### Scenario: The steps are in order

- **WHEN** the section "Turn on drift detection" is read
- **THEN** its numbered steps are, in order: merge; plan the shared root from main and gate it with `bin/tf-plan-check --shared` with `import 0, add 2, change 0, destroy 0`; apply; `aws dynamodb update-table --table-name <table> --deletion-protection-enabled` for both tables, checked with `aws dynamodb describe-table --table-name <table> --query Table.DeletionProtectionEnabled --output text` printing `True`; cut release v0.5.34, checked by its "Plan gate" summary showing `import 0, add 0, change 1, destroy 0` and only the Lambda; `gh variable set AWS_DRIFT_ROLE_ARN --repo greeterhq/greeter-http` from the `drift_role_arn` output; `gh workflow run drift.yml --repo greeterhq/greeter-http --ref main`, checked by no drift and protection `True` in both environments; and each step has a "Check" line and an "If it fails" line

#### Scenario: Drift has a response

- **WHEN** the section "Turn on drift detection" is read
- **THEN** it has a subsection that says how to find the drifted resource from the job summary and how to make the live value match the reviewed configuration on main through a release, and that a failing deletion protection check is fixed with the same `aws dynamodb update-table --deletion-protection-enabled` command followed by a manual `drift.yml` run, never by setting the value to `false` and never by a local `terraform apply`
- **AND** it says that after a "Roll back prod" the next drift run reports `module.api.aws_lambda_function.this` with only `filename` changed (the local zip path), that this is expected and clears at the next CD deploy, and that any other changed attribute is real drift
