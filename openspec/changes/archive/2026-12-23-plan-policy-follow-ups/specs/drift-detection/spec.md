# Spec Delta

## ADDED Requirements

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
