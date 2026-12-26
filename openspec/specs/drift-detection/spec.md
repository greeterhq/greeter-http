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

### Requirement: The plan step writes the plan file and reports that it planned

The plan step of `drift.yml` SHALL write the plan with `-out` to
`$GITHUB_WORKSPACE/tmp/drift-<env>.tfplan`. Before it exits, it SHALL write
`planned=true` to `$GITHUB_OUTPUT` when `terraform plan` exits 0 or 2, and not
when it exits 1. Its exit codes, its log and its summary SHALL stay as the
requirement "Drift fails the job and is summarised without values" says.

#### Scenario: The plan is written to a file in tmp

- **WHEN** the plan step runs with a `terraform` that exits 0, in other runs 2 and 1, and logs its arguments
- **THEN** in each run the plan call has `-out=$GITHUB_WORKSPACE/tmp/drift-<env>.tfplan` as well as `-chdir=release/infra/terraform/greeter-http`, `-lock=false` and `-detailed-exitcode`, and the call has no `-out` anywhere else

#### Scenario: A finished plan is marked as planned

- **WHEN** the plan step runs with a `terraform` that exits 0, in another run 2, and in a third 1
- **THEN** the first run exits 0 and `$GITHUB_OUTPUT` holds the line `planned=true`, the second run exits 1 with the summary of a drift and `$GITHUB_OUTPUT` holds the line `planned=true`, and the third run exits 1 and `$GITHUB_OUTPUT` holds no `planned` line

### Requirement: The drift plan is checked against the policies

Before the AWS credentials step, `drift.yml` SHALL run `bin/install-conftest`
from the main checkout. After the plan step, a step `Check the drift plan
against the policies`, also after drift was found, SHALL write `terraform show
-json` of the plan to `tmp/`, run conftest with `policy/plan` of the main
checkout, and fail the job on a denial or an error with one fixed `::error::`
line that names the environment and no value.

#### Scenario: Conftest is installed from main before the credentials

- **WHEN** the drift job is read
- **THEN** a step whose `run` is exactly `bin/install-conftest`, with no `working-directory` and no `env`, comes after the `hashicorp/setup-terraform` step and before the step that checks `AWS_DRIFT_ROLE_ARN` and before the `aws-actions/configure-aws-credentials` step, and no `run` body or `working-directory` of a step before the credentials step names `release/`

#### Scenario: The policy step runs after drift and only when a plan was written

- **WHEN** the step `Check the drift plan against the policies` is read
- **THEN** it comes after the plan step and before the deletion protection step, its `if` is `${{ !cancelled() && steps.plan.outputs.planned == 'true' }}`, and neither it nor the plan step has `continue-on-error`

#### Scenario: A clean plan is summarised as policy pass

- **WHEN** the policy step runs with a `terraform` whose `show -json` exits 0 and a `conftest` stub that exits 0
- **THEN** the step exits 0, its output is empty, `terraform` was called as `-chdir=release/infra/terraform/greeter-http show -json $GITHUB_WORKSPACE/tmp/drift-<env>.tfplan` with its stdout in `$GITHUB_WORKSPACE/tmp/drift-<env>.json` and its stderr appended to `tmp/drift-<env>.txt`, and the summary gets exactly a fenced `text` block holding the line `policy: pass`

#### Scenario: A denial fails the job and is listed without values

- **WHEN** the policy step runs with a `conftest` stub that exits 1 with JSON whose failure messages are `log-group-kms-key: module.api.aws_cloudwatch_log_group.access`, `dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this`, the first of these again, `::error::forged`, a message that holds a newline and a second line `log-group-retention: module.api.aws_cloudwatch_log_group.access`, and a message of 301 characters
- **THEN** the summary gets exactly a fenced `text` block holding the lines `policy: dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this` and `policy: log-group-kms-key: module.api.aws_cloudwatch_log_group.access`, sorted bytewise and each once, the step exits 1, and its output is exactly `::error::the policy check of the drift plan of <env> failed; the job summary says why`

#### Scenario: An error fails the job and is summarised as policy error

- **WHEN** the policy step runs with a `terraform` whose `show -json` exits 1, in other runs with no `conftest` file, with a `conftest` stub that exits 2 with no JSON, one that exits 2 with JSON that holds a matching denial, one that exits 1 with output that is not JSON, and one that exits 1 with JSON that has no failure or no failure message that matches
- **THEN** in each run the summary gets exactly a fenced `text` block holding the line `policy: error`, the step exits 1 with the same fixed `::error::` output, and in the run with the failed `show` conftest was not called

#### Scenario: Conftest runs by its path, with the policies of main and a bare environment

- **WHEN** the policy step runs sealed with `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` and `GITHUB_TOKEN` set, a `conftest` stub at `$RUNNER_TEMP/conftest/conftest`, a decoy `conftest` on the step's `PATH` that logs a marker, and a `release/policy/plan` directory in the workspace
- **THEN** the decoy never ran, the stub was called with `test --policy $GITHUB_WORKSPACE/policy/plan --output json $GITHUB_WORKSPACE/tmp/drift-<env>.json`, its environment, apart from `PWD`, `SHLVL` and `_`, is exactly `PATH`, `HOME` and `XDG_DATA_HOME`, none of the variables the step had is in it, `HOME` and `XDG_DATA_HOME` are one directory that was empty when the stub started and is removed after the call, and the `run` body calls `env -i` followed by `${RUNNER_TEMP}/conftest/conftest`

#### Scenario: No plan value reaches the log, the summary or an artifact

- **WHEN** the policy step runs with a `terraform` whose `show -json` prints a marker value on stdout and on stderr, and a `conftest` stub that prints the marker on stdout and on stderr, in a run that passes, one that denies and one that errors, and the steps of the drift job are read
- **THEN** the marker is in none of the step's output and none of the summary, it is in files under `tmp/` only, and no step of the job uses `actions/upload-artifact` or `actions/cache`

#### Scenario: A backtick run in an address does not close the summary fence

- **WHEN** the policy step runs with a `conftest` stub that exits 1 with the failure message ``log-group-retention: module.api.aws_cloudwatch_log_group.this["a```b"]``
- **THEN** the fence of the block in the summary has more backticks than the longest run inside it, and the block holds the line `policy: ` followed by that message

#### Scenario: The deletion protection check runs after a failed policy step

- **WHEN** the step that runs `aws dynamodb describe-table` is read
- **THEN** it comes after the policy step and its `if` is still `${{ !cancelled() && steps.outputs.outcome == 'success' }}`, so it runs after a failed policy step

### Requirement: The runbook explains a policy failure of a drift run

`docs/runbooks/adopt-terraform.md` SHALL say, in the subsection "When drift is
reported" of "Turn on drift detection", that the nightly run checks its plan
with the policies of `main`, so a stricter policy can fail a run before the
next release, that this is intended, and what to do about a `policy:` line in
the job summary.

#### Scenario: The subsection says why a run can fail before a release

- **WHEN** the subsection "When drift is reported" is read
- **THEN** it has an entry that names the step `Check the drift plan against the policies`, says that a failure shows as `policy: <rule-id>: <address>` lines or `policy: error` in the job summary, that the policies come from `main` while the configuration comes from the applied release, that a stricter policy can therefore fail the nightly run before the next release, and that this is intended

#### Scenario: The subsection says what to do about a policy line

- **WHEN** the same entry is read
- **THEN** it says to read the job summary, to look up the fix of the rule id in the section "Policy on pull request", to fix the configuration through a pull request and the normal apply or release, and never to apply locally, and that for `policy: error` the reader runs `drift.yml` again by hand once and tells the maintainer when it repeats

#### Scenario: The entry holds no email address, secret or token

- **WHEN** the entry is read
- **THEN** it holds no `@`, no `ghp_`, `github_pat_` or `AKIA` string and no 12-digit account id

### Requirement: The drift summary fence is longer than any backtick run

In the exit code 2 branch of the step "Plan for drift", the resource addresses and the `Plan:` line SHALL be written to their own file under `tmp/`, and that file SHALL go to the job summary in a fence longer than any backtick run in it and at least three backticks. `planned=true`, the exit codes, the log and every other summary text SHALL stay as they are.

#### Scenario: Addresses without backticks get a three-backtick fence

- **WHEN** the plan step runs with a `terraform` that exits 2 and prints `# module.api.aws_lambda_function.this will be updated in-place` and `Plan: 0 to add, 1 to change, 0 to destroy.`
- **THEN** the summary is `### Drift (stage)`, a blank line, a line of exactly three backticks followed by `text`, the address, the `Plan:` line and a line of exactly three backticks, the output file has `planned=true`, and the step exits 1

#### Scenario: An address with a backtick run gets a longer fence

- **WHEN** the plan step runs with a `terraform` that exits 2 and prints the address `module.api.aws_cloudwatch_log_group.this["a```b"]` and a `Plan:` line
- **THEN** the summary holds one fenced block whose fence is four backticks, the whole address and the `Plan:` line are inside the block, and the summary has no other fence line
