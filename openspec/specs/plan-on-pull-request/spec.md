# plan-on-pull-request Specification

## Purpose
Plan every pull request that changes the greeter-http Terraform root against stage and prod with a read-only role, fail a stateful destroy unless an admin or maintainer approved it, and report both plans in one pull request comment that holds no plan values.

## Requirements

### Requirement: The workflow plans pull requests that change the Terraform root

`.github/workflows/plan.yml` SHALL run on every `pull_request` of the types
`opened`, `synchronize`, `reopened`, `labeled` and `unlabeled`, with no path
filter and top-level `permissions` `{}`. A plan job SHALL plan only for a pull
request from this repository that changes a relevant file, and otherwise
SHALL write a notice to its summary, skip its later steps and pass. A plan job
that plans with `vars.AWS_PLAN_ROLE_ARN` empty SHALL fail with a fixed
`::error::` before credentials.

#### Scenario: Triggers paths and permissions

- **WHEN** `.github/workflows/plan.yml` is read
- **THEN** its only trigger is `pull_request`, with `types` exactly `opened`, `synchronize`, `reopened`, `labeled` and `unlabeled` and no `paths` or `paths-ignore`, there is no `pull_request_target`, `workflow_dispatch` or `schedule`, the top-level `permissions` is `{}`, and `concurrency` has a group that holds `github.event.pull_request.number` and `cancel-in-progress: true`

#### Scenario: A pull request from a fork plans nothing

- **WHEN** the first step of a plan job, the fork check, runs with the head repository `someone/greeter-http` and the base repository `greeterhq/greeter-http`
- **THEN** it exits 0, appends a notice to `$GITHUB_STEP_SUMMARY` that says no plan runs for a pull request from a fork, writes `fork=true` to `$GITHUB_OUTPUT` (also when the head repository is empty, as for a deleted fork, or differs only in letter case), and every later step of the job, the relevance check included, has an `if` that requires `steps.<fork check>.outputs.fork != 'true'`, so no relevance lookup, credentials, Terraform or `gh` step runs

#### Scenario: A pull request from this repository is planned

- **WHEN** the fork check runs with the head repository and the base repository both `greeterhq/greeter-http`
- **THEN** it exits 0, writes `fork=false` to `$GITHUB_OUTPUT` and writes no notice, and the relevance check runs next

#### Scenario: Only a change to a relevant file is planned

- **WHEN** the relevance check, the step after the fork check, runs with a stubbed `gh` that lists the pull request's changed files (`pulls/<n>/files`, paginated) and finds no `filename` or `previous_filename` that is under `infra/terraform/greeter-http/` or is `bin/tf-plan-check`, `bin/package-lambda`, `.github/workflows/plan.yml` or `docs/slos.yaml`, for example only `README.md` and `lib/greeter_http/app.rb`
- **THEN** it exits 0, writes `relevant=false` to `$GITHUB_OUTPUT`, appends a notice to `$GITHUB_STEP_SUMMARY` that says no relevant file changed and no plan runs, and every later step of the job has an `if` that also requires `steps.<relevance check>.outputs.relevant == 'true'`, so the job passes with no credentials, Terraform or approval step run, and with any one of those files as a `filename` or as the `previous_filename` of a rename it writes `relevant=true` and no notice

#### Scenario: A failed change lookup counts as relevant

- **WHEN** the relevance check runs with a stubbed `gh` that fails, returns output that is not a list of files, or returns 3000 or more files, or runs with a pull request number that does not match `^[0-9]+$`
- **THEN** each run exits 0, writes `relevant=true`, appends one fixed line to `$GITHUB_STEP_SUMMARY` that says the change lookup failed and the plan runs, and never calls `gh` with a number that does not match that pattern

#### Scenario: Every file the root reads is in the relevant list

- **WHEN** every `.tf` file of `infra/terraform/greeter-http` is read, and each call of `templatefile` or of a function whose name starts with `file` is resolved against the root
- **THEN** each path argument is either `var.lambda_zip` or a literal built from `${path.module}` that resolves to a file under `infra/terraform/greeter-http/` or to a file the relevance check lists, and the example fails for a call whose path is any other expression or resolves to a file outside that list, such as `${path.module}/../../../README.md`

#### Scenario: A missing plan role ARN fails before credentials

- **WHEN** the step that holds `${{ vars.AWS_PLAN_ROLE_ARN }}` in its `env` runs with that value empty
- **THEN** it exits 1 after printing exactly `::error::the repository variable AWS_PLAN_ROLE_ARN is not set`, and it comes after the relevance check and before `aws-actions/configure-aws-credentials` in the job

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

### Requirement: Pull request mode of the plan gate prints a report without values

`bin/tf-plan-check --pull-request [--allow-stateful-destroy] PLAN_JSON` SHALL
print on stdout, in order, a gate line, one line per resource change that is
not a no-op or a read, sorted by address, and a `plan-digest:` line, the
SHA-256 of the sorted address and action pairs of those changes. It SHALL
print no value from the plan, and SHALL exit 0 when it passes, 1 for an
unapproved stateful destroy, and 2 for an unreadable plan or a usage error.

#### Scenario: A plan with no change prints the empty digest

- **WHEN** the mode reads a plan whose resource changes are all no-ops or reads
- **THEN** stdout is exactly `plan-check: import 0, add 0, change 0, destroy 0` and `plan-digest: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`, stderr is empty and it exits 0

#### Scenario: Changes are listed with attribute names

- **WHEN** the mode reads a plan that updates `module.api.aws_lambda_function.this` with a changed `filename` and `source_code_hash` and an unknown `version`, creates `module.observability.aws_sns_topic.paging`, and replaces `module.observability.aws_synthetics_canary.health` with `zip_file` forcing the replacement
- **THEN** stdout has the gate line `plan-check: import 0, add 2, change 1, destroy 1`, then the lines `module.api.aws_lambda_function.this: update filename, source_code_hash, version (known after apply)`, `module.observability.aws_sns_topic.paging: create` and `module.observability.aws_synthetics_canary.health: replace zip_file` in address order, then the `plan-digest:` line, and it exits 0
- **AND** the gate line always has the form `plan-check: import N, add N, change N, destroy N`, each change line has the form `<address>: <action>`, followed for an update by ` <attribute>, <attribute>` naming each changed attribute and `<attribute> (known after apply)` for each unknown one, and for a replace by the attributes that force it, and when the same plan also imports `module.api.aws_dynamodb_table.this` with no other change, that change is listed as `module.api.aws_dynamodb_table.this: import`, because an import counts as a change, and the gate line starts with `plan-check: import 1,`

#### Scenario: The digest covers sorted address and action pairs

- **WHEN** the mode reads two plans that hold the same addresses and actions in a different order and with different attribute names and values
- **THEN** both print the same `plan-digest:` value, equal to the SHA-256 in lowercase hex of the lines `<address>\t<action>\n` of the listed changes, sorted bytewise and joined with no separator, and a third plan that differs in one action prints a different value

#### Scenario: No plan value is printed

- **WHEN** the mode reads a plan whose `before`, `after`, `before_sensitive` and `after_sensitive` hold marker strings, including a changed environment variable and an alarm description
- **THEN** no marker appears on stdout or stderr

#### Scenario: Names are made printable

- **WHEN** the mode reads a plan whose address and attribute name hold a newline and an escape character
- **THEN** each of them is printed as `?`, and stdout holds only the lines the format allows

#### Scenario: Bad input and bad flags exit 2

- **WHEN** the mode reads a file that does not exist, is not JSON or has no `resource_changes` list, or `--allow-stateful-destroy` is given with `--release`, with `--shared`, or without a mode, or two paths are given
- **THEN** it exits 2, prints one `plan-check:` or `usage:` line on stderr that holds no plan value, and prints nothing on stdout

### Requirement: A stateful destroy fails unless an admin or maintainer approved it

In `--pull-request` mode, a stateful destroy SHALL exit 1 with one stderr line
per resource unless `--allow-stateful-destroy` is given: a delete or replace
of a resource of an exactly matched stateful type, or an update that turns a
protection setting off. `plan.yml` SHALL pass the flag only when the pull
request has the label `allow-stateful-destroy` now and an admin or maintainer
added it last. Any lookup failure SHALL count as no approval and SHALL NOT
fail the approval step.

#### Scenario: Deleting or replacing a stateful type fails

- **WHEN** the mode reads a plan that deletes, in separate runs, one resource of each of the six stateful types `aws_dynamodb_table`, `aws_kms_key`, `aws_s3_bucket`, `aws_cloudwatch_log_group`, `aws_sns_topic` and `aws_apigatewayv2_api`, and a plan that replaces one of each (a change whose actions include `delete`)
- **THEN** each run exits 1, stdout still holds the full report with its `plan-digest:` line, and stderr has exactly one line `<address>: <delete or replace> of <type> needs the label allow-stateful-destroy`

#### Scenario: Other changes to stateful types and stateless deletes pass

- **WHEN** the mode reads a plan that updates the table's `deletion_protection_enabled`, updates a log group's `retention_in_days`, creates a bucket, deletes an `aws_cloudwatch_metric_alarm`, and deletes an `aws_s3_bucket_lifecycle_configuration`
- **THEN** it exits 0 and stderr is empty, the last delete passing because types match exactly and not by prefix

#### Scenario: Turning off protection counts as a stateful destroy

- **WHEN** the mode reads a plan that updates an `aws_dynamodb_table` with `deletion_protection_enabled` from `true` to `false`, in a separate run an `aws_dynamodb_table` whose `point_in_time_recovery` block has `enabled` from `true` to `false` or is removed, and in a third run an `aws_kms_key` with `is_enabled` from `true` to `false`
- **THEN** each run exits 1 with one stderr line `<address>: update of <type> turns off <attribute> and needs the label allow-stateful-destroy`, where `<attribute>` is `deletion_protection_enabled`, `point_in_time_recovery` or `is_enabled`, and with `--allow-stateful-destroy` each exits 0, an update of the same attributes from `false` to `true` exits 0 without the flag, and a change of the log group's `retention_in_days` or of the KMS key's `policy` exits 0 without the flag

#### Scenario: The approval flag passes a stateful destroy

- **WHEN** the mode reads a plan that deletes an `aws_dynamodb_table` and replaces an `aws_kms_key`, with `--allow-stateful-destroy` before the path
- **THEN** it exits 0, stderr is empty and stdout is the same as without the flag

#### Scenario: Approval needs the label and an admin or maintainer

- **WHEN** the approval step runs with a stubbed `gh` whose label list (`issues/<n>/labels`) holds `allow-stateful-destroy`, whose last `labeled` event for it in the issue events API (`issues/<n>/events`) names the actor `octo-admin`, and whose collaborator permission lookup (`collaborators/octo-admin/permission`) returns `role_name` `admin`, and again with `maintain`
- **THEN** both runs write `approved=true` to `$GITHUB_OUTPUT`, and with `role_name` `write`, `triage`, `read` or `none`, or with the label absent from the label list, the run writes `approved=false`

#### Scenario: The actor who last added the label counts

- **WHEN** the stubbed events hold a `labeled` event by an admin, then an `unlabeled` event, then a `labeled` event by an actor whose `role_name` is `write`, and in a second run the same events in the opposite actor order
- **THEN** the first run writes `approved=false` and the second `approved=true`, and `labeled` events for other labels are ignored

#### Scenario: A failed lookup is no approval

- **WHEN** the approval step runs with a stubbed `gh` that fails the label list, fails the events call, returns no `labeled` event for the label, returns an actor that is null or not matching `^[A-Za-z0-9-]+(\[bot\])?$`, returns 404 for the permission lookup, or runs with a pull request number that does not match `^[0-9]+$`
- **THEN** each run exits 0, writes `approved=false`, never calls the permission API with an actor that does not match that pattern, and appends one fixed line to `$GITHUB_STEP_SUMMARY` that says why there is no approval and holds no actor name

#### Scenario: The gate gets the flag only from the approval step

- **WHEN** the gate step of a plan job is read, and run with `APPROVED` set to `true`, to `false` and to an empty string
- **THEN** it passes `--allow-stateful-destroy` only when `APPROVED` is exactly `true`, `APPROVED` is set from `${{ steps.<approval>.outputs.approved }}` in `env`, and no `run` body holds a `${{` expression

### Requirement: Plan output goes only to a file

Because the repository is public, a plan job SHALL write the output and JSON of the plan and of the policy check only to files under `$GITHUB_WORKSPACE/tmp/` on the runner. On failure the job log SHALL hold only the plan's `Error:` lines and fixed `::error::` messages. The job summary and the comment SHALL hold only the output and stderr lines of `bin/tf-plan-check --pull-request`, the `policy:` lines and fixed text. No plan file, plan JSON or full plan text SHALL be uploaded as an artifact.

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

### Requirement: One comment per pull request is written by a job with no AWS access

`plan.yml` SHALL have a comment job that needs both plan jobs, has
`permissions` exactly `pull-requests: write`, no `id-token`, no `environment`,
no `uses:` step and no checkout. It SHALL keep
one comment per pull request, found by a hidden marker and updated in place,
with one section per environment. When neither plan job planned, it SHALL
only update an existing comment to say so, and SHALL create none. It SHALL run when a plan job failed, and not for a fork pull
request or a cancelled run.

#### Scenario: The comment job has no AWS access and runs no pull request code

- **WHEN** the comment job of `plan.yml` is read
- **THEN** its `needs` are exactly the two plan jobs, its `permissions` are exactly `pull-requests: write`, it has no `environment`, no step has `uses`, it runs no pull request code, no `run` body mentions `terraform`, `aws`, `ruby`, `bin/`, `pr/` or `git`, and the report text reaches the shell only through `env` from `needs.<plan job>.outputs`

#### Scenario: The report reaches the comment job as one base64 line

- **WHEN** the gate step runs with a stubbed `bin/tf-plan-check` whose report holds newlines, a line equal to a heredoc delimiter, `::set-output` and `::add-mask::` lines
- **THEN** the job output `report` it writes to `$GITHUB_OUTPUT` is exactly one line of base64 characters that decodes to the report, `$GITHUB_OUTPUT` holds no other key written from report text, the report is cut to 30000 characters before it is encoded, and the comment step decodes it before it builds the body

#### Scenario: A stale run does not overwrite a newer comment

- **WHEN** the comment step runs with a stubbed `gh` whose `pulls/<n>` answer has a `head.sha` different from `github.event.pull_request.head.sha`
- **THEN** it writes no comment, appends a fixed line to `$GITHUB_STEP_SUMMARY`, and exits 0, and with equal values it writes the comment

#### Scenario: The comment job runs after a failed plan job

- **WHEN** the `if` of the comment job is evaluated
- **THEN** it is true when a plan job failed and the pull request head repository is this repository, and false when the run was cancelled or the head repository is not this repository

#### Scenario: The comment is found by its marker and updated in place

- **WHEN** the comment step runs with a stubbed `gh` that lists the pull request's comments
- **THEN** it updates the comment by `PATCH` when `github-actions[bot]` already has a comment that starts with the marker `<!-- greeter-http-terraform-plan -->`, creates one comment by `POST` when none has, ignores a comment that holds the marker but is by another user, never creates a second comment, and uses a comment id or a pull request number in an API path only when it matches `^[0-9]+$`

#### Scenario: The comment has a section per environment

- **WHEN** the comment body is built from a report for each environment, and from one plan job that failed
- **THEN** the body starts with the marker, then a line with the 40-character head commit that was planned, has the headings `### Terraform plan (stage)` and `### Terraform plan (prod)` in that order, each followed by that job's report in a fenced block, or by the fixed line `The plan failed. See the workflow run.` when that job planned and produced no report, and holds nothing else from the plan

#### Scenario: Nothing is written when no plan ran

- **WHEN** the comment step runs with a stubbed `gh` and the job output `planned` of both plan jobs, set from the relevance check's `relevant`, is not `true`, once with a `github-actions[bot]` comment that starts with the marker and once with none, and again with only one of them `true`
- **THEN** with the marked comment it reads `pulls/<n>` and, when `head.sha` equals `github.event.pull_request.head.sha`, updates that comment by `PATCH` to a body of exactly the marker and the line `No relevant file changed at <head sha>. No plan ran.`, where `<head sha>` is that 40-character commit, and with a different `head.sha` it calls no `PATCH` and appends the stale-run line to `$GITHUB_STEP_SUMMARY`
- **AND** with no marked comment it calls no `POST` and no `PATCH` and appends one fixed line to `$GITHUB_STEP_SUMMARY` that says no plan ran, every run exits 0, and when only one job planned, the section of the job that did not plan holds the fixed line `No relevant file changed. No plan ran.`

#### Scenario: The report cannot break out of its fence

- **WHEN** a report holds a line with a run of three backticks, another with five, a `<!--` and an `@octocat`, and the report is longer than 30000 characters
- **THEN** the fence around it has more backticks than the longest run inside it, each environment's section is cut to 30000 characters of report with the fixed last line `Report truncated.`, the body built from two reports at that cut is at most 65536 characters, and the body holds no text outside a fenced block except the marker, the headings and fixed lines

### Requirement: Every action is pinned and any error fails the job

Every `uses:` in `plan.yml` SHALL be pinned to a 40-character commit SHA with
an exact `vX.Y.Z` comment, and the SHAs SHALL be the ones `drift.yml` uses for
the same actions. The workflow SHALL fail closed: any step error fails its
job, no step has `continue-on-error`, and no workflow expression is
interpolated into a `run` body.

#### Scenario: Every action is pinned to a commit SHA

- **WHEN** `bin/check-action-pins .github/workflows/plan.yml` runs
- **THEN** it exits 0, and each `uses:` of `plan.yml` has the same SHA as the `uses:` of that action in `.github/workflows/drift.yml`

#### Scenario: A step error fails the job

- **WHEN** `plan.yml` is read
- **THEN** `defaults.run.shell` is `bash`, no step and no job has `continue-on-error`, no plan job step has an `if` that holds `always()`, `failure()` or `cancelled()`, the approval step has no `continue-on-error` and handles every lookup failure itself, and the gate step ends with `exit "${gate}"`

#### Scenario: Values reach the shell only through env

- **WHEN** every `run` body of `plan.yml` is read
- **THEN** none contains `${{`, and every value taken from the event, from `vars`, from `needs` or from a step output reaches the script through an `env:` entry

### Requirement: The runbook turns on plan on pull request

`docs/runbooks/adopt-terraform.md` SHALL have a section "Plan on pull
request" with numbered user steps, each with a "Check" line and an "If it
fails" line: apply the shared root, set `AWS_PLAN_ROLE_ARN`, create the label
`allow-stateful-destroy`, open a test pull request, and add the required
status checks to the ruleset `main-protection`.

#### Scenario: The steps are in order

- **WHEN** the section "Plan on pull request" is read
- **THEN** its numbered steps are, in order: plan the shared root from main with `TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"`, gate it with `bin/tf-plan-check --shared` printing `plan-check: import 0, add 2, change 0, destroy 0` with only `module.plan_role.aws_iam_role.this` and `module.plan_role.aws_iam_role_policy.this` created, apply it and remove the plan files; `gh variable set AWS_PLAN_ROLE_ARN --repo greeterhq/greeter-http --body "$(TFS output -raw plan_role_arn)"`; `gh label create allow-stateful-destroy --repo greeterhq/greeter-http --description "Approve deleting or replacing a stateful resource in a Terraform plan" --color D93F0B`; a test pull request that changes only a comment line in `infra/terraform/greeter-http/main.tf`, checked by both plan checks passing, one comment with a section per environment each showing `plan-check: import 0, add 0, change 0, destroy 0` and a `plan-digest:` line, the Lambda function not listed, a second push updating the same comment, each plan check's job summary showing that the relevance check ran without its change-lookup-failed line, and, with the label added by an admin, the job summary reporting that approval was found; and the update of `main-protection` with `gh api`

#### Scenario: Each step has a check and a recovery

- **WHEN** each numbered step of the section is read
- **THEN** it has a line that starts with `Check:` and a line that starts with `If it fails:`, and every file it writes under `tmp/` is removed in the same step or the next

#### Scenario: The ruleset command lists the six checks

- **WHEN** the last step of the section is read
- **THEN** it finds the ruleset id with `gh api repos/greeterhq/greeter-http/rulesets`, reads the ruleset, and writes it back with `gh api --method PUT` and `--input`, keeping every rule that is not `required_status_checks`, with `strict_required_status_checks_policy` `true` and the contexts exactly `Linting`, `Terraform`, `Functional Test`, `OpenSpec`, `Terraform plan (stage)` and `Terraform plan (prod)`, and its Check line reads the ruleset back and compares those six contexts and the strict setting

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
how to fix each of the ten rules, that the policies come from `main`, so
a pull request's own change to `policy/` applies only after it merges, and what
`policy: error` means.

#### Scenario: The section says how to read a denial

- **WHEN** the section "Policy on pull request" is read
- **THEN** the heading appears exactly once, the text says that a denial appears in the job summary of the plan check and as a `policy:` line in the plan comment, that its form is `policy: <rule-id>: <address>`, that it holds no value, and that the reader finds the value in the Terraform configuration or in a local plan the user runs

#### Scenario: Every rule has a fix

- **WHEN** the section is read for each of the ten rule ids `dynamodb-deletion-protection`, `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled`, `kms-key-rotation`, `log-group-retention`, `log-group-kms-key`, `iam-wildcard-resource`, `iam-not-action-or-resource`, `iam-admin-managed-policy` and `iam-broad-resource`
- **THEN** each rule id appears in the section with one sentence that says what to change to fix it, and the section names `iam-wildcard-resource` with the allowlist in `policy/plan/iam.rego` as the place to read the allowed actions

#### Scenario: The section says the policies come from main

- **WHEN** the section is read
- **THEN** it says the policies are read from the base commit of the pull request, that a change to `policy/` is not used for the plan of the pull request that makes it, that a pull request that changes only `policy/` runs no plan, and that `conftest verify` in the `Terraform` job tests such a change

#### Scenario: The section holds no email address, secret or token

- **WHEN** the section is read
- **THEN** it holds no `@`, no `ghp_`, `github_pat_` or `AKIA` string and no 12-digit account id

#### Scenario: The section says what policy: error means

- **WHEN** the section is read for the sentence about `policy: error`
- **THEN** the sentence says the check could not run or left no valid result, says to re-run the check once and then tell the maintainer of this repository, and neither it nor the section says that conftest did not run on the runner
