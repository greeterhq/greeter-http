# apply-on-merge Specification

## Purpose
Applies the Terraform of a merged pull request to stage and then prod, only when the plan made at merge is the plan the pull request was reviewed with, and when the stateful-destroy gate and the plan policies pass.

## Requirements

### Requirement: Apply runs only on a push to main that changes a relevant path

`apply.yml` SHALL run on `push` to `main` with a `paths` filter equal to the relevant paths of `plan.yml`. It SHALL have no other trigger, and no `workflow_dispatch`.

#### Scenario: The only trigger is a push to main

- **WHEN** the `on` of `apply.yml` is read
- **THEN** it is exactly `push` with `branches` `main` and a `paths` list, and it has no `workflow_dispatch`, `pull_request`, `schedule` or `repository_dispatch`

#### Scenario: The paths equal the relevant paths of plan.yml

- **WHEN** the `paths` of `apply.yml` are compared with the `RELEVANT_PATHS` of the relevance step of `plan.yml`
- **THEN** they hold the same entries, the directory entry `infra/terraform/greeter-http/` written as `infra/terraform/greeter-http/**`, and no other entry

### Requirement: Stage applies first and prod applies after it, each in its own environment

`apply.yml` SHALL have the job `Apply (stage)` with environment `stage`, and the job `Apply (prod)` with environment `prod` and `needs` on the stage job. Each job SHALL assume `vars.AWS_DEPLOY_ROLE_ARN`. The workflow permissions SHALL be exactly `contents: read`, `id-token: write`, `pull-requests: read` and `issues: read`.

#### Scenario: The jobs are named, ordered and tied to environments

- **WHEN** the jobs of `apply.yml` are read
- **THEN** there are exactly two, named `Apply (stage)` and `Apply (prod)`, with `environment` `stage` and `prod`, the prod job `needs` the stage job, and each has a step using `aws-actions/configure-aws-credentials` with `role-to-assume` `${{ vars.AWS_DEPLOY_ROLE_ARN }}`

#### Scenario: Permissions are the four and no job widens them

- **WHEN** the `permissions` of the workflow and of each job are read
- **THEN** the workflow's are exactly `contents: read`, `id-token: write`, `pull-requests: read` and `issues: read`, and no job has a `permissions` key that grants more

#### Scenario: Actions are pinned and checkouts keep no credentials

- **WHEN** the `uses:` values of `apply.yml` are read
- **THEN** `bin/check-action-pins .github/workflows/apply.yml` exits 0, the SHAs equal those `plan.yml` uses for the same actions, and every `actions/checkout` step sets `persist-credentials: false`

### Requirement: A run applies only the pull request that merged its commit, on the first attempt

Each apply job SHALL continue only when `github.run_attempt` is 1 and exactly one pull request of the commit `github.sha` is merged into `main` with a `merge_commit_sha` equal to `github.sha`. It SHALL retry the lookup, up to 5 tries 10 seconds apart, while no pull request matches or `gh` fails. Otherwise it SHALL print an `::error::` line and apply nothing. A re-run, a push with no pull request, and a pull request merged into another branch therefore apply nothing.

#### Scenario: Exactly one matching merged pull request continues

- **WHEN** the lookup step runs on attempt 1 with a stubbed `gh` that lists one pull request, merged, with base `main` and a `merge_commit_sha` equal to `github.sha`, and in another run lists none on the first two lookups and the match on the third, with `sleep` stubbed
- **THEN** each run exits 0 and writes the pull request number and its head SHA to `$GITHUB_OUTPUT`, and the retry run made three lookups and two `sleep 10` calls

#### Scenario: No match, or more than one, fails

- **WHEN** the lookup runs with a stubbed `gh` and a stubbed `sleep` that lists no pull request, an open one, a merged one with another `merge_commit_sha`, a merged one with a base other than `main`, or fails, on every lookup, and in another run lists two matching ones
- **THEN** each run exits 1 with an `::error::` line, writes nothing to `$GITHUB_OUTPUT`, prints no `gh` error text, and no AWS credentials step has run, the runs that never match made exactly 5 lookups and 4 `sleep 10` calls, and the two-match run made 1 lookup and no `sleep`

#### Scenario: A re-run applies nothing

- **WHEN** the lookup runs with `github.run_attempt` 2 and a stubbed `gh` that would list one matching pull request
- **THEN** it exits 1 with an `::error::` line before it calls `gh`, and writes nothing to `$GITHUB_OUTPUT`

### Requirement: The merged tree must equal the pull request head tree and keep the workflow and lock file

Before any AWS credentials exist, each apply job SHALL compare the tree of `github.sha` with the tree of the merged pull request's head commit, and `apply.yml` and `.terraform.lock.hcl` of `github.sha` with those of `github.event.before`. A difference or an unreadable value SHALL print an `::error::` line and apply nothing.

#### Scenario: Equal trees continue

- **WHEN** the tree step runs with a stubbed `gh` that returns the same tree SHA for `github.sha` and for the head SHA, and with the two files equal in both checkouts
- **THEN** it exits 0

#### Scenario: Different or unreadable trees fail

- **WHEN** the tree step runs with different tree SHAs, with a malformed tree SHA, or with a failing `gh`
- **THEN** each run exits 1 with an `::error::` line that names no tree SHA, prints no `gh` error text, and it comes before `aws-actions/configure-aws-credentials`

#### Scenario: A changed workflow or lock file fails

- **WHEN** the tree step runs with equal trees and `apply.yml` differing between the checkouts, in another run the lock file differing, and in others either file missing
- **THEN** each run exits 1 with an `::error::` line that names neither file's content

### Requirement: The merge plan is made as plan.yml makes it and goes only to files

Each apply job SHALL read `release_tag` from its environment's state, package that release's zip, and plan with `-var release_tag=<that value>`, `-var root_ref=<github.sha>`, `-lock-timeout=10m` and `-out tmp/<env>.tfplan`. The output of init, the state read, the package step and the plan SHALL go only to files under `tmp/`. A failure SHALL log only `Error:` lines with each ARN and 12-digit number masked.

#### Scenario: The plan call has the decided arguments

- **WHEN** the plan step runs with a stubbed `terraform` that logs its arguments and a `release_tag` of `v0.5.34`
- **THEN** the logged `plan` call holds `-chdir=merge/infra/terraform/greeter-http`, `-lock-timeout=10m`, `-input=false`, `-var release_tag=v0.5.34`, `-var root_ref=<github.sha>` and `-out` naming `tmp/<env>.tfplan`, and no `-lock=false`

#### Scenario: A failed plan logs only Error lines

- **WHEN** the plan step runs with a stubbed `terraform` that prints a marker value and an `Error:` line, and exits 1
- **THEN** the step's output holds the `Error:` line cut to 300 characters between `::stop-commands::` markers, and a fixed `::error::` line, the marker is in neither the output nor the summary, and the step exits 1

#### Scenario: Masked values and files for init, state read and package

- **WHEN** the init, state read, package and plan steps run with stubs that print a marker on both streams and fail with an `Error:` line holding an `arn:aws:iam::123456789012:role/x` string and a bare 12-digit number
- **THEN** the markers are in no step output and no summary, the printed `Error:` line holds `REDACTED` where the ARN and the number were, and no `run` body of `apply.yml` sets `-x` or `TF_LOG`

### Requirement: The stateful-destroy gate and the policy check pass before any apply

Before any apply, each apply job SHALL run `bin/tf-plan-check --pull-request`, with `--allow-stateful-destroy` only when the label `allow-stateful-destroy` was last added to the merged pull request by an admin or maintainer, not after its `merged_at`, and then the conftest policy check as `plan.yml` runs it. Tools and `policy/plan` SHALL come from `github.event.before`. A failing gate SHALL stop the job before the digest check.

#### Scenario: The approval is looked up again for the merged pull request

- **WHEN** the approval and gate steps run with a stubbed `gh` and `bin/tf-plan-check` that logs its arguments, for a label last added by an admin before `merged_at`, by an admin after `merged_at`, by a writer, and absent
- **THEN** the gate call holds `--allow-stateful-destroy` only for the admin run before `merged_at`, and the lookup used the merged pull request's number

#### Scenario: The tools and policies come from the commit before the merge

- **WHEN** the checkout steps and the `run` bodies of each apply job are read, and the step that checks `github.event.before` is run sealed with a valid value, with 40 zeros, with an empty value and with values that are not 40 lowercase hex characters
- **THEN** the checkout into the workspace root has `ref` `github.event.before`, the checkout of `github.sha` goes to `merge/`, both with `persist-credentials: false`, `bin/tf-plan-check`, `bin/package-lambda`, `bin/install-conftest` and `policy/plan` are named only without a `merge/` prefix, and no `run` body executes a file under `merge/bin` or `merge/policy`; the check of `github.event.before` (its `env` passes it and its `run` tests for 40 lowercase hex characters) comes before the checkout into the workspace root, which comes before the checkout into `merge/` (a checkout into the root cleans it), and both checkouts come before the lookup and tree steps; the valid value exits 0 and each other value exits 1 with a fixed `::error::` line that does not print the value

#### Scenario: A denied plan or a failed gate applies nothing

- **WHEN** the gate runs with a stubbed `bin/tf-plan-check` that exits 1, or conftest that denies a resource or writes `policy: error`
- **THEN** the job exits 1 with a fixed `::error::` line, the digest, empty-plan and apply steps do not run, and the log holds no plan value

### Requirement: The merge plan digest must equal the digest the pull request was reviewed with

After the other gates and before any apply, each apply job SHALL compare the `plan-digest:` of its plan with the digest in its environment's section of the pull request's `github-actions[bot]` plan comment, which starts with `<!-- greeter-http-terraform-plan -->` and names the pull request's head SHA. Exactly one such comment SHALL exist. Any other result SHALL fail the job.

#### Scenario: Equal digest and head SHA pass

- **WHEN** the digest step runs with a stubbed `gh` whose comment names the head SHA and holds the same `plan-digest:` in the environment's section
- **THEN** it exits 0 and prints nothing

#### Scenario: plan.yml writes the format the digest check reads

- **WHEN** the comment job of `plan.yml` is read
- **THEN** its `run` body writes the marker `<!-- greeter-http-terraform-plan -->` first, then `Planned commit: ` followed by the head SHA, and one section headed `### Terraform plan (stage)` and one `### Terraform plan (prod)`, each section holding the report with its `plan-digest:` line, and the `policy:` lines may follow that line

#### Scenario: A mismatch or a missing piece fails

- **WHEN** the digest step runs with a different digest, another head SHA, no bot comment, two bot comments with the marker, a comment by another author, a section that says no plan ran, a section with two `plan-digest:` lines, a malformed digest, or a failing `gh`
- **THEN** each run exits 1 with a fixed `::error::` line that names no digest, the comment text is not in the output, and the apply step does not run

### Requirement: The saved plan is applied last, and an empty plan applies nothing

After every gate, each apply job SHALL run `terraform apply -input=false -lock-timeout=10m tmp/<env>.tfplan` with output only to a file, log only `Error:` lines on failure, and add a summary line naming the environment, the pull request number and the digest. An empty plan SHALL write a notice and apply nothing.

#### Scenario: A passing plan is applied and summarised

- **WHEN** the apply step runs with a stubbed `terraform` that logs its arguments and the gates passed
- **THEN** the `apply` call has `-chdir=merge/infra/terraform/greeter-http`, `-input=false`, `-lock-timeout=10m` and the plan file, its output went to a file, and `$GITHUB_STEP_SUMMARY` holds one line with `<env>`, `#<pull request number>` and the digest

#### Scenario: An empty plan writes a notice and applies nothing

- **WHEN** the steps run with a plan whose digest is that of no changes
- **THEN** the job exits 0 with a notice in the summary, the stubbed `terraform` logs no `apply`, and the prod job still runs

#### Scenario: A failed apply logs only Error lines

- **WHEN** the apply step runs with a stubbed `terraform` that prints a marker value and an `Error:` line and exits 1
- **THEN** the step's output holds only the cut `Error:` line between `::stop-commands::` markers, with an ARN or 12-digit number in it masked, and a fixed `::error::` line, the marker is absent, and the step exits 1

### Requirement: Applies queue in their own group that no other workflow shares

`apply.yml` SHALL set `concurrency` with the group `apply-on-merge` and `cancel-in-progress: false`, a group that no other workflow uses, and in particular not `cd-deploy`.

#### Scenario: The group is its own and never cancels a running apply

- **WHEN** the `concurrency` of `apply.yml` is compared with that of every other workflow file
- **THEN** it is `apply-on-merge` with `cancel-in-progress` false, and no other workflow has the group `apply-on-merge`, and `apply.yml` does not use `cd-deploy`

### Requirement: The runbook explains apply on merge and its recovery

`docs/runbooks/adopt-terraform.md` SHALL have a section "Apply on merge" that explains the three gates, the approval of prod, and the recovery after a failed gate or a digest mismatch: nothing is applied, and a new pull request that touches the Terraform applies when it merges.

#### Scenario: The section names the gates and the approval of prod

- **WHEN** the section "Apply on merge" is read
- **THEN** the heading appears once, the text names the stateful-destroy gate, the policy check and the digest check in that order, says that stage applies before prod, and says that prod waits for approval by the reviewers of the `prod` environment

#### Scenario: The section explains recovery and a missing permission

- **WHEN** the section is read
- **THEN** it says that after a failed gate or a digest mismatch nothing is applied, that a new pull request touching the Terraform applies on merge, that a re-run applies nothing, that a merge which changes `apply.yml` or the lock file applies nothing, and that a change the CD roles lack permission for fails at the apply and is fixed by an IAM change in `infra/terraform/shared`

#### Scenario: The section holds no email address, secret or token

- **WHEN** the section is read
- **THEN** it holds no `@`, no `ghp_`, `github_pat_` or `AKIA` string and no 12-digit account id
