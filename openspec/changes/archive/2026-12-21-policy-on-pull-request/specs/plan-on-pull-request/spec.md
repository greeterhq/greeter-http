## ADDED Requirements

### Requirement: Each plan job checks the plan against the base policies before the gate

After the plan, each plan job SHALL check the plan JSON against `policy/plan`
of the base checkout, with the conftest that the base checkout's
`bin/install-conftest` installs. The policy step SHALL exit 0, print nothing and
write only `policy: pass`, `policy: <rule-id>: <address>` or `policy: error`
lines to `tmp/policy-<env>.txt`. The gate step SHALL fail the job on any denial,
on `policy: error`, or when the result is missing, and `bin/tf-plan-check` SHALL
still decide.

#### Scenario: The install step runs the script of the base checkout

- **WHEN** the steps of each plan job are read
- **THEN** the step named `Install conftest` has the `run` body exactly `bin/install-conftest` and no `uses`, `env`, `working-directory` or `${{`, it comes after `hashicorp/setup-terraform` and before `aws-actions/configure-aws-credentials`, there is exactly one in each job, and no step before it runs `conftest`

#### Scenario: The policy step runs after the plan and before the approval lookup

- **WHEN** the steps of each plan job are read
- **THEN** the step named `Check the plan against the policies` comes after the plan step and before the approval lookup and the gate, there is exactly one in each job, it has no `continue-on-error`, no `working-directory`, no `${{` in its `run` body and no `env` entry, its `if` is the same as the `if` of the plan step, and the `env` of the gate step is still only `APPROVED`

#### Scenario: The policies come from the base checkout only

- **WHEN** the policy step runs sealed with a stubbed `conftest` at `$RUNNER_TEMP/conftest/conftest` that logs its arguments
- **THEN** the logged call is `test --policy $GITHUB_WORKSPACE/policy/plan --output json` followed by `$GITHUB_WORKSPACE/tmp/plan-<env>.json`, with no argument that holds `pr/`, and no `run` body of the job names a path under `pr/policy` or `pr/bin`

#### Scenario: conftest runs with only PATH, HOME and XDG_DATA_HOME set

- **WHEN** the policy step runs sealed with `GH_TOKEN`, `AWS_ACCESS_KEY_ID`, `AWS_SESSION_TOKEN`, `GITHUB_OUTPUT` and `RUNNER_TEMP` set, a stubbed `conftest` at `$RUNNER_TEMP/conftest/conftest` that logs its environment and lists the directory `HOME` names, and a decoy `conftest` on the step's `PATH` that logs a marker
- **THEN** the logged environment, apart from `PWD`, `SHLVL` and `_`, which the stub's own shell sets, is exactly `PATH`, `HOME` and `XDG_DATA_HOME`, none of the variables the step had is in it, `HOME` and `XDG_DATA_HOME` are the same directory, which was empty when the stub started and is neither the step's own `HOME` nor the workspace, the decoy never ran, the `run` body calls `env -i PATH=<path> HOME=<dir> XDG_DATA_HOME=<dir>` followed by `${RUNNER_TEMP}/conftest/conftest`, `<dir>` comes from `mktemp -d`, and the directory is removed after the call

#### Scenario: conftest output goes only to files

- **WHEN** the policy step runs with a stubbed `conftest` that exits 1 with JSON on stdout that holds one denial and a marker value, and prints a second marker on stderr
- **THEN** stdout went to `tmp/policy-<env>.json` and stderr to `tmp/policy-<env>.err`, neither marker is in the step's output, in `$GITHUB_STEP_SUMMARY` or in `tmp/policy-<env>.txt`, and the step's output is empty

#### Scenario: A denial is written as policy lines

- **WHEN** the policy step runs with a stubbed `conftest` that exits 1 with JSON whose failure messages are `log-group-kms-key: module.api.aws_cloudwatch_log_group.access`, `dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this`, the first of these again, `::error::forged`, a message that holds a newline and a second line `log-group-retention: module.api.aws_cloudwatch_log_group.access`, and a message of 301 characters
- **THEN** `tmp/policy-<env>.txt` holds exactly `policy: dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this` and `policy: log-group-kms-key: module.api.aws_cloudwatch_log_group.access`, sorted bytewise and each once, the step's output is empty, and the step exits 0

#### Scenario: A conftest error is written as policy error

- **WHEN** the policy step runs with a stubbed `conftest` that exits 2 with no JSON, in other runs exits 2 with JSON that holds a matching denial, exits 1 with output that is not JSON, exits 1 with JSON that has no failure or no failure message that matches, and in another has no `conftest` file
- **THEN** in each run `tmp/policy-<env>.txt` holds exactly `policy: error`, the step's output is empty, and the step exits 0

#### Scenario: A clean plan is written as policy pass

- **WHEN** the policy step runs with a stubbed `conftest` that exits 0
- **THEN** `tmp/policy-<env>.txt` holds exactly `policy: pass`, the step's output is empty, and the step exits 0

#### Scenario: The gate fails when the policy did not pass

- **WHEN** the gate step runs with a stubbed `bin/tf-plan-check` that exits 0 and prints a report, and `tmp/policy-<env>.txt` holding `policy: pass`, in another run the two lines `policy: dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this` and `policy: log-group-kms-key: module.api.aws_cloudwatch_log_group.access`, and in a third `policy: error`
- **THEN** in each run the report in `$GITHUB_STEP_SUMMARY` and the decoded job output `report` are the output of `bin/tf-plan-check` followed by the lines of that file, and nothing else is added, the run with `policy: pass` exits 0, and the other two exit 1 after both are written, with stdout exactly `::error::the policy check of <env> failed; the job summary says why`

#### Scenario: A missing or unreadable policy result fails the gate

- **WHEN** the gate step runs with a stubbed `bin/tf-plan-check` that exits 0 and `tmp/policy-<env>.txt` absent, empty, holding `policy: pass` and a second line, holding `policy: PASS`, holding a line with an escape character, or holding `policy: error` and a denial line
- **THEN** each run exits 1, the report ends with exactly one `policy: error` line and holds no line of the file, and stdout is exactly `::error::the policy check of <env> failed; the job summary says why`

#### Scenario: The plan gate still runs and still decides

- **WHEN** the gate step runs with a stubbed `bin/tf-plan-check` that logs its arguments, with `APPROVED` `true` and `false` and `tmp/policy-<env>.txt` holding `policy: pass`, a denial line or `policy: error`, and in other runs the stub exits 1 with a blocked line on stderr, with the file holding `policy: pass` and with it holding a denial line
- **THEN** the stub ran in every run with `--pull-request`, `--allow-stateful-destroy` only when `APPROVED` is `true`, and `$GITHUB_WORKSPACE/tmp/plan-<env>.json`, and in the runs where the stub exits 1 the step exits 1 with stdout exactly `::error::the plan gate of <env> failed; the job summary says why`, whichever the policy result is

### Requirement: A change to policy alone does not plan

`policy/` SHALL NOT be a relevant path of `plan.yml`, because the plan of a
pull request uses the policies of its base commit. A pull request that changes
only files under `policy/` SHALL pass both plan checks without a plan.

#### Scenario: The relevant list does not hold policy

- **WHEN** the `RELEVANT_PATHS` of the relevance check of each plan job is read
- **THEN** it is exactly `infra/terraform/greeter-http/`, `bin/tf-plan-check`, `bin/package-lambda`, `.github/workflows/plan.yml` and `docs/slos.yaml`, and no entry starts with `policy`

#### Scenario: A pull request that changes only policy plans nothing

- **WHEN** the relevance check runs with a stubbed `gh` that lists only `policy/plan/iam.rego`, `policy/plan/iam_test.rego` and a file renamed from `policy/plan/old.rego` to `policy/plan/new.rego`
- **THEN** it exits 0, writes `relevant=false` to `$GITHUB_OUTPUT`, appends the notice that no relevant file changed and no plan runs, and with `infra/terraform/greeter-http/main.tf` also in the list it writes `relevant=true`

### Requirement: The runbook explains a policy denial

`docs/runbooks/adopt-terraform.md` SHALL have a section "Policy on pull
request" that explains how to read a denial line `policy: <rule-id>: <address>`,
how to fix each of the nine rules, and that the policies come from `main`, so
a pull request's own change to `policy/` applies only after it merges.

#### Scenario: The section says how to read a denial

- **WHEN** the section "Policy on pull request" is read
- **THEN** the heading appears exactly once, the text says that a denial appears in the job summary of the plan check and as a `policy:` line in the plan comment, that its form is `policy: <rule-id>: <address>`, that it holds no value, and that the reader finds the value in the Terraform configuration or in a local plan the user runs

#### Scenario: Every rule has a fix

- **WHEN** the section is read for each of the nine rule ids `dynamodb-deletion-protection`, `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled`, `kms-key-rotation`, `log-group-retention`, `log-group-kms-key`, `iam-wildcard-resource`, `iam-not-action-or-resource` and `iam-admin-managed-policy`
- **THEN** each rule id appears in the section with one sentence that says what to change to fix it, and the section names `iam-wildcard-resource` with the allowlist in `policy/plan/iam.rego` as the place to read the allowed actions

#### Scenario: The section says the policies come from main

- **WHEN** the section is read
- **THEN** it says the policies are read from the base commit of the pull request, that a change to `policy/` is not used for the plan of the pull request that makes it, that a pull request that changes only `policy/` runs no plan, and that `conftest verify` in the `Terraform` job tests such a change

#### Scenario: The section holds no email address, secret or token

- **WHEN** the section is read
- **THEN** it holds no `@`, no `ghp_`, `github_pat_` or `AKIA` string and no 12-digit account id

## MODIFIED Requirements

### Requirement: Plan output goes only to a file

Because the repository is public, a plan job SHALL write the plan's stdout and
stderr, its JSON, and the stdout, stderr and JSON of the policy check only to
files under `$GITHUB_WORKSPACE/tmp/` on the
runner. On failure the job log SHALL hold only lines that start with `Error:`
from the plan and fixed `::error::` messages. The job summary and the comment
SHALL hold only the output of `bin/tf-plan-check --pull-request`, its stderr
lines, the `policy:` lines of the policy check and fixed text. No plan file, plan JSON or full plan text SHALL be
uploaded as an artifact.

#### Scenario: Plan output is written to files on the runner

- **WHEN** the plan step runs with a stubbed `terraform` that prints a marker value on stdout and on stderr
- **THEN** both streams went to `tmp/plan-<env>.txt`, `terraform show -json` went to `tmp/plan-<env>.json`, and the marker is in neither the step's output nor `$GITHUB_STEP_SUMMARY`

#### Scenario: A failed plan logs only Error lines

- **WHEN** the plan step runs with a stubbed `terraform` that exits 1 after writing a line `Error: something failed`, detail lines and a marker value
- **THEN** the step's output holds the `Error:` line, any `│ Error:` form of it cut to 300 characters, between a `::stop-commands::<token>` line and the `::<token>::` line that ends it with a token made at run time, and a fixed `::error::` message after it, and neither a detail line nor the marker, and the step fails

#### Scenario: The summary shows only the gate report

- **WHEN** the gate step runs with a stubbed `bin/tf-plan-check` that prints a report on stdout and a blocked line on stderr, `tmp/policy-<env>.txt` holding `policy: pass`, and `tmp/plan-<env>.txt` holds a marker value
- **THEN** `$GITHUB_STEP_SUMMARY` holds a heading naming the environment, the report followed by the line `policy: pass` in a fenced block whose fence has more backticks than the longest run inside it, the blocked line inside a fenced block built the same way, and fixed text, the marker is absent, the step's log holds no report line, no blocked line and no `policy:` line, and the step exits with the gate's exit code

#### Scenario: No artifact is uploaded

- **WHEN** the steps of `plan.yml` are read
- **THEN** the `uses:` values are only `actions/checkout`, `ruby/setup-ruby`, `hashicorp/setup-terraform` and `aws-actions/configure-aws-credentials`, there is no `upload-artifact`, `download-artifact` or `cache` step, and no `run` body calls `gh run`, `gh release` or `gh api` with a file upload

### Requirement: Each environment is planned at the pull request head with the deployed release

`plan.yml` SHALL have two plan jobs, `Terraform plan (stage)` and
`Terraform plan (prod)`, each with `permissions` exactly `contents: read`,
`id-token: write`, `issues: read` and `pull-requests: read`, no
`environment`, and `role-to-assume` set to `${{ vars.AWS_PLAN_ROLE_ARN }}`.
Each job SHALL read `release_tag` and `root_ref` from its environment's state,
package that release's Lambda zip as drift detection does, and plan the pull
request head's root with `-lock=false`.

#### Scenario: Jobs are named and limited

- **WHEN** the jobs of `plan.yml` are read
- **THEN** each of the two plan jobs has `permissions` exactly `contents: read`, `id-token: write`, `issues: read` and `pull-requests: read`, the jobs that assume the plan role are exactly two, with `name` `Terraform plan (stage)` and `Terraform plan (prod)`, their `permissions`, `runs-on`, `env`, `steps` and `outputs` are equal after the environment name `stage` or `prod` is replaced by a placeholder, and neither job has `strategy`

#### Scenario: Steps run in the decided order

- **WHEN** the steps of a plan job are read
- **THEN** they are, in this order: the fork check, the relevance check, the plan role check, a checkout of `github.event.pull_request.base.sha` into the workspace root, a checkout of `github.event.pull_request.head.sha` into `pr/`, both with `persist-credentials: false`, the lock file check, Ruby and Terraform setup, the conftest install (the step `Install conftest`), `aws-actions/configure-aws-credentials`, a `terraform init` of the workspace root's `infra/terraform/greeter-http` with `-backend-config=backend/<env>.hcl` and `-lockfile=readonly`, the step that reads `release_tag` and `root_ref` with `terraform output -raw`, `bin/package-lambda` for `release_tag` into `$GITHUB_WORKSPACE/tmp/lambda-release.zip`, a `terraform init` of `pr/infra/terraform/greeter-http` with the same arguments, the plan, the policy check (the step `Check the plan against the policies`), the approval lookup and the gate

#### Scenario: A changed lock file stops the plan before credentials

- **WHEN** the lock file check runs with `pr/infra/terraform/greeter-http/.terraform.lock.hcl` different from the base checkout's file, or with either file missing
- **THEN** it exits 1 with a fixed `::error::` message that names neither file's content, it comes before `aws-actions/configure-aws-credentials`, and with identical files it exits 0

#### Scenario: Values from state are checked before use

- **WHEN** the step that reads the outputs runs with a `release_tag` that is not `v<major>.<minor>.<patch>` or a `root_ref` that is not 40 lowercase hex characters
- **THEN** it exits 1 with a fixed `::error::` message that holds neither value, before `bin/package-lambda` or the plan runs, and with valid values it writes both to `$GITHUB_OUTPUT`

#### Scenario: The plan is read only and uses the deployed code

- **WHEN** the plan step runs with stubbed `terraform`
- **THEN** it ran `terraform -chdir=pr/infra/terraform/greeter-http plan` with `-lock=false`, `-input=false`, `-no-color`, `-var-file=<env>.tfvars`, `-var lambda_zip=$GITHUB_WORKSPACE/tmp/lambda-release.zip`, `-var release_tag=<release_tag from state>`, `-var root_ref=<root_ref from state>` and `-out` under `$GITHUB_WORKSPACE/tmp/`, so the Lambda function shows no change, and no step of `plan.yml` runs `terraform apply`, `terraform import` or `terraform state`

#### Scenario: Tools come from the base commit

- **WHEN** the checkouts and the `run` steps of a plan job are read
- **THEN** `bin/tf-plan-check` and `bin/package-lambda` are run from the workspace root, which holds the base commit, no `run` step executes a file under `pr/` except through `terraform -chdir=pr/infra/terraform/greeter-http`, and the checkout of the head has `path: pr`
