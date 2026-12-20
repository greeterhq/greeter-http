## Context

The service root `infra/terraform/greeter-http` plans stage and prod from
the same code with `<env>.tfvars` and `backend/<env>.hcl`. CD applies a saved
plan per release and gates it with `bin/tf-plan-check --release`, which lets
only the Lambda function through. `drift.yml` plans both environments every
night with the read-only role `greeter-http-drift`: it reads `release_tag` and
`root_ref` from state, packages that release with `bin/package-lambda` into
`$GITHUB_WORKSPACE/tmp/lambda-release.zip`, and plans with `-lock=false`.
Everything else is applied by the user from `main`, after merge.

This change reuses that machinery before merge. The repository is public, so
the plan, which holds attribute values, must never leave the runner.

## Goals / Non-goals

Goals: a reviewer sees, on the pull request, which resources a change would
create, update, delete or replace in each environment, without values; a
delete or replace of a stateful resource needs an admin or maintainer.

Non-goals: see proposal.md.

## Workflow outline

`plan.yml`, on every `pull_request` with no `paths` filter (D9), top-level
`permissions: {}`, `defaults.run.shell: bash` (`bash -eo pipefail`),
concurrency group per pull request number with `cancel-in-progress: true`.

Jobs `plan-stage` ("Terraform plan (stage)") and `plan-prod`
("Terraform plan (prod)"), identical but for the environment, each with
`permissions` exactly `contents: read`, `id-token: write`, `issues: read` and
`pull-requests: read`:

1. Fork check. Writes `fork=true|false` and, for a fork, a notice.
   Every later step requires `fork != 'true'`.
   Relevance check (D9, D10). Lists the pull request's changed files with
   `gh api --paginate pulls/<n>/files` and writes `relevant=true|false`. With
   no relevant file it writes a notice; every later step requires
   `relevant == 'true'`, so the job passes. A failed lookup writes
   `relevant=true`. The job output `planned` is set from `relevant`.
2. Plan role check (`vars.AWS_PLAN_ROLE_ARN` set, else fixed `::error::`).
3. Checkout the base commit into the workspace root (tools), and the head
   commit into `pr/`, both `persist-credentials: false`. Lock file check:
   the head's `.terraform.lock.hcl` must equal the base's (Security
   considerations, S1).
4. Ruby, Terraform, credentials (`vars.AWS_PLAN_ROLE_ARN`).
5. `terraform init` of the base root, read `release_tag` and `root_ref`,
   validate both, `bin/package-lambda` into
   `$GITHUB_WORKSPACE/tmp/lambda-release.zip`.
6. `terraform init` of `pr/infra/terraform/greeter-http`, then plan
   (`-lock=false`, `-out`), `show -json`, all to files.
7. Approval lookup (label, last actor, permission).
8. Gate: `bin/tf-plan-check --pull-request [--allow-stateful-destroy]`, report
   to the job summary and to a job output, exit with the gate's code.

Job `comment` needs both, `pull-requests: write` only, no checkout, no `uses`.
When neither plan job's `planned` is `true`, it only updates an existing
marked comment to say no plan ran, and creates none.

The two plan jobs are written out twice, not as a matrix, because a matrix
job's outputs overwrite each other and the comment job needs both reports.
A spec example fails when the two copies differ.

## Decisions

### D1. The OIDC subject is `repo:greeterhq@343557488/greeter-http@1411751625:pull_request`

Every other role in the shared root trusts a subject of the ID-based form
`repo:greeterhq@343557488/greeter-http@1411751625:<suffix>`, because the
repository has `use_immutable_subject: true`. The plan role uses the same
prefix with the suffix GitHub puts in the token of a `pull_request` event,
`pull_request`. The module builds `StringEquals` on `sub` and on the
`sts.amazonaws.com` audience, so there is no wildcard: the role cannot be
assumed from a branch, a tag, an environment or `pull_request_target`.

Consequences, accepted:

- The subject fixes the event and the repository, not the workflow or the
  pull request. Any workflow of a pull request from this repository that has
  `id-token: write` can assume the role, including a workflow the pull request
  itself changes. The role only reads, and only people with write access can
  open such a pull request, because a fork's token cannot request an OIDC
  token.
- A job that uses a GitHub environment gets a different subject. The plan jobs
  declare no `environment`, the same rule as the drift job.
- This suffix is not checked against a live token until the test pull request
  of the runbook step 4. "Not authorized to perform sts:AssumeRoleWithWebIdentity"
  there means the subject differs; fix `plan_subjects` in `shared.tfvars`.

### D2. The plan role reuses `policies/drift.json`, with no copy

`module.plan_role` sets `policy_json = file("${path.module}/${var.drift_policy_file}")`.
A plan needs the reads a nightly drift plan needs: both environments'
resources, `s3:GetObject` on the two service state objects and no lock file,
which is why the plan runs with `-lock=false`. A copy would drift from the
original: a read added to `drift.json` for a new resource would fail the
nightly run or the pull request plan, whichever copy was forgotten, and the
copy would need its own validation. Reusing the variable means the existing
validations (T4, no wildcard action, reads only) already guard both roles, and
there is no `plan_policy_file` variable to point the plan role at a wider
policy.

Trade-off: widening `drift.json` widens both roles. The validation that it
holds only reads limits that. `policies/README.md` says so. Its sections now
describe five roles.

### D3. The comment job has no `id-token`

The plan role's trust is the `pull_request` subject, so any job of the run
that has `id-token: write` can assume it. The comment job handles text derived
from the pull request (addresses and attribute names from the pull request's
own Terraform) and holds a token that can write to the pull request. If it
also had `id-token: write`, one job would hold both a GitHub write token and
AWS read access, and the text it handles is attacker-influenced. With no
`id-token`, no checkout and no `uses:` step, a flaw in how it builds a comment
can at worst write a wrong comment. For the same reason the plan jobs have
`issues: read` and `pull-requests: read` and no write permission: Terraform code from the pull request
runs in them with AWS credentials, so they cannot write to GitHub. The
comment job reads the reports only from job outputs, through `env`.

### D4. The stateful types

The guard matches the `type` of each `resource_changes` entry exactly, not by
prefix, and acts on a `delete` action, which covers a delete and a replace.
The types of the root, from the modules at tag v0.1.0
(`kms-key`, `dynamodb-counter`, `lambda-http-api`, `observability`):

| Type | Stateful? | Why |
|---|---|---|
| `aws_dynamodb_table` | yes (required) | Holds the counts and idempotency records. |
| `aws_kms_key` | yes (required) | Everything encrypted with it becomes unreadable. |
| `aws_s3_bucket` | yes (required) | Canary artifacts. |
| `aws_cloudwatch_log_group` | yes (required) | The function's and the API's logs. |
| `aws_sns_topic` | yes | A replaced topic loses its subscriptions and gets a new ARN that every alarm action points to. |
| `aws_apigatewayv2_api` | yes | Its id is the public URL, pinned in the inventory, in the smoke URL check, in `PROD_API_ID` and in the drift policy's ARNs. A replace changes the URL clients use. |
| `aws_lambda_function` | no | Code only. Its name, and so its ARN, does not change on a replace. |
| `aws_iam_role`, `aws_iam_role_policy`, `aws_iam_role_policy_attachment` | no | Rebuilt from configuration. A replaced function role needs the CD and drift policies updated, but loses no data. |
| `aws_cloudwatch_metric_alarm`, `aws_cloudwatch_composite_alarm`, `aws_cloudwatch_dashboard` | no | Rebuilt from configuration. Alarm history is not kept. |
| `aws_sns_topic_subscription` | no | None is live (`alarm_email` is empty). |
| `aws_synthetics_canary` | no | Run history only. |
| `aws_apigatewayv2_stage`, `_route`, `_integration`, `aws_lambda_permission` | no | Rebuilt from configuration. |
| `aws_s3_bucket_*` configuration resources | no | Exact match leaves them out on purpose: deleting a lifecycle rule or an encryption setting loses no object. |

If a reviewer disagrees with a row, the list is one constant in
`bin/tf-plan-check`, and the spec scenario names all six types.

### D5. Tools come from the base commit, the Terraform root from the head

Like `cd.yml` and `drift.yml`, `bin/tf-plan-check` and `bin/package-lambda`
come from a trusted checkout (the pull request's base commit), and only the
Terraform root is the head, in `pr/`. A pull request therefore cannot weaken
the gate that judges its own plan. The outputs `release_tag` and `root_ref`
are read with the base root, so a pull request that deletes an output cannot
break or steer the read.

Limits, stated plainly:

- The workflow file of a `pull_request` run is the pull request's own, so a
  pull request with write access can edit `plan.yml`. The guard is a review
  aid, not a security boundary. The enforcement is CD's `--release` gate and
  the CD role's permissions, which this change does not touch.
- `terraform init` and `plan` of the head execute whatever its configuration
  asks of providers (for example an `external` data source added with its own
  lock file entry) with the plan role's credentials. They are read-only and
  limited to this account's service state and the two environments' resources.
- A pull request that changes `bin/tf-plan-check` is judged by the old gate in
  the workflow; its own RSpec examples run in CI.
- The pull request that adds `plan.yml` fails its own plan jobs on the missing
  variable. That is expected, and the checks are not required until runbook
  step 5.

### D6. The report format and the digest

stdout, in this order: the gate line, one line per change, `plan-digest:`.
The action is `create`, `update`, `delete`, `replace` or `import` (a change
with `importing` set is `import`, whatever else it does). `no-op` and `read`
are left out. Update lines name the changed attributes and the unknown ones
with `(known after apply)`, the replace line names the attributes that force
it, as the other modes do, so the helpers are shared.

The digest input is `<address>\t<action>\n` per listed change, sorted
bytewise, concatenated. A tab is the separator because `for_each` keys put
spaces inside addresses. Attribute names and values are not part of it, so it
changes when the set of changed resources or an action changes, and a
reviewer can compare it between pushes. An empty plan hashes the empty
string.

The only helper that may move out of `TfPlanCheckShared` and
`TfPlanCheckRelease` is `action`, into `TfPlanCheck`, where the new module
uses it. The `--shared` mode changes only in how it picks the shape of a
plan: any import means the adoption plan, else a create of `module.plan_role`
resources means the plan role plan, else the drift role plan. Their existing
specs must stay green unedited.

### D7. The approval lookup

In the plan job, with `GH_TOKEN` from `github.token` and `issues: read`:

1. The labels of the pull request now (`issues/<n>/labels`), because a re-run
   keeps the original event payload.
2. The `labeled` events for `allow-stateful-destroy` (`issues/<n>/events`,
   paginated), the last one's `actor.login`, checked against
   `^[A-Za-z0-9-]+(\[bot\])?$` before use in a path.
3. `collaborators/<login>/permission`, field **`role_name`**. The `permission`
   field maps maintain to write, so it cannot tell a maintainer from a
   writer. Only `admin` and `maintain` approve. A custom role of another name
   does not.

Every failure leaves `approved=false`. The step writes one fixed summary line
for the outcome and no actor name. Whether `GITHUB_TOKEN` with
`issues: read` may call the permission endpoint is not verified from the
documentation; it fails closed if it may not, and runbook step 4 checks it
with the label added by an admin.

### D8. Output surfaces

- Plan stdout and stderr, `tfplan` and `show -json` go to files under
  `tmp/` on the runner. No artifact step exists.
- A failed plan logs `^(│ )?Error:` lines and a fixed `::error::`.
- The report is the only plan-derived text that leaves the runner. It holds
  addresses, actions and attribute names from the pull request's own
  configuration, never values. `printable` replaces control characters. The
  comment job fences it with more backticks than its longest run, cuts it at
  60000 characters and finds its own comment by the marker among
  `github-actions[bot]` comments, so another user's comment with the marker is
  neither edited nor trusted.
- Guard failure lines go on stderr of the gate and are written to the summary
  and the report, not to the log.

### D9. No path filter; each plan job decides whether to plan

Decided as option (a) of the former risk 1. With `paths:`, the workflow does
not run at all for a pull request that touches none of the paths, and a
required status check that never reports stays "Expected", so the pull
request cannot merge. Runbook step 5 makes both plan checks required, so
`plan.yml` has no `paths` filter and runs on every pull request.

Each plan job has a relevance check right after the fork check and before
the plan role check and credentials. It reads the pull request's changed
files (`pulls/<n>/files`, paginated, `filename` and, for a rename,
`previous_filename`) and compares them with the list in D10. With no relevant
file it writes `relevant=false` and a notice to the job summary; every later
step has an `if` that requires `relevant == 'true'`, so the job reports a
pass. Any lookup failure, an answer that is not a list of files, 3000 or more
files (the API's cap, so the list may be cut) or a pull request number that is
not digits counts as relevant: the job plans, which is the safe side. The job
output `planned` carries `relevant` to the comment job. When neither job
planned, the comment job creates no comment, so an unrelated pull request
gets none.

Consequences, accepted:

- The jobs run, and report, on every pull request. An unrelated pull request
  costs two short jobs that never ask for credentials.
- The plan jobs get `pull-requests: read` for the `pulls/<n>/files` lookup,
  in addition to `contents: read`, `id-token: write` and `issues: read`. It is
  a read permission; the plan jobs still hold no write permission. Runbook
  step 4 checks that the relevance check ran without its lookup-failed line.
- A pull request that was relevant and later is not (a revert) must not keep
  a plan that no longer applies. When neither job planned and a marked
  comment exists, the comment job checks, as for any comment, that the head
  commit is still the one it handled, then updates the comment by `PATCH` to
  the marker and the fixed line `No relevant file changed at <head sha>. No
  plan ran.` With no marked comment it calls no `POST`.

### D10. The relevant files

Decided for the former risk 2. A change to any of these files is relevant:

| Pattern | Why |
|---|---|
| `infra/terraform/greeter-http/**` | The root itself, its tfvars and backend files. |
| `bin/tf-plan-check` | The gate. |
| `bin/package-lambda` | Builds the zip the plan uses. |
| `.github/workflows/plan.yml` | This workflow. |
| `docs/slos.yaml` | Read by `main.tf` with `yamldecode(file("${path.module}/../../../docs/slos.yaml"))`; it drives the alarms. |

"Every other file the root reads with `file`, `templatefile` or `yamldecode`"
is part of the list. Today the only such file outside the root is
`docs/slos.yaml`. The root also calls `filebase64sha256(var.lambda_zip)`,
whose path is the zip `bin/package-lambda` builds on the runner, not a file
in the repository. A spec example (`every-file-the-root-reads-is-in-the-relevant-list`)
reads every `.tf` file of the root, resolves each `templatefile` and `file*`
call, and fails when a call reads a file outside this list or its path is not
a literal built from `${path.module}` (`var.lambda_zip` excepted), so a new
file read cannot be added without adding it here and to the relevance check.

## Security considerations

Review of this change as written (specs, design, tasks). The repository is
public; the plan role can read both environments' service state. Findings
marked "code" are in `tasks.md`; "accepted" ones have a stated reason.

**S1. Pull request Terraform runs code with AWS credentials. Medium. Code.**
`terraform plan` of the head can run a provider's code, for example a
`data "external"` block with its own lock file entry (D5 notes this).
`-lockfile=readonly` does not help, because the head supplies the lock file.
Fix: before credentials exist, fail the job unless the head's
`.terraform.lock.hcl` equals the base's. A pull request that really changes
providers then gets no plan until a maintainer reviews it and merges the lock
change on its own; the job says so with a fixed message. Module sources need
no check: a module cannot run code at plan time without a provider.
Scenario `a-changed-lock-file-stops-the-plan-before-credentials`, tasks 4.2.

**S2. Write access to the repository means read access to the state. Medium. Accepted, with a check.**
The trust condition fixes the event and the repository, not the workflow
(D1). A collaborator with write access can push a branch that edits `plan.yml`
and prints state to the public log, and nothing in this change can stop that,
because the workflow file of a `pull_request` run comes from the branch. The
role's reach is the nightly drift role's reach: both environments' resources
and the two service state objects, with `kms:Decrypt` only through Lambda.
Compensating controls: the ruleset and the number of people with write
access; the state must hold no secret. The function's environment variables are
configuration only (`variables.tf`), and `alarm_email` is empty. Runbook
step 1 adds a Check that no `function_environment` value in either tfvars file
is a secret, and the intro tells the user to keep write access small. The
role cannot reach another role: their trust requires an environment or the
main branch subject, which a pull request token never has.

**S3. A job output crossing to the comment job could inject outputs or workflow commands. Medium. Code.**
A multi-line job output written with a fixed heredoc delimiter lets a report
line equal to the delimiter end the value and write further outputs, and a
multi-line value echoed in the `env:` block of the comment job's log can put a
line that starts with `::` at the start of a log line. Fix: the report is cut
to 60000 characters and base64-encoded into one line before it is written, and
decoded in the comment job. Scenario
`the-report-reaches-the-comment-job-as-one-base64-line`, task 4.3.

**S4. Terraform `Error:` headlines go to the log. Low. Code.**
They are the one plan-derived text in the log and can hold identifiers, or
text from a pull request's own configuration. Fix: print them cut to 300
characters between `::stop-commands::<token>` and its end token, with a
token made at run time, as `bin/pact-pending-warnings` does. Task 4.2.

**S5. The summary could be broken out of its fence. Low. Code.**
The comment had a fence rule; the job summary did not. Fix: the summary uses
the same fence function, and the stderr lines of the gate go in a fence too.
Task 4.3.

**S6. A stale run could overwrite a newer comment. Low. Code.**
`cancel-in-progress` cancels the older run, but an older comment job that has
already started can still write after the newer one. A reviewer would then
read a plan of an older commit. Fix: the comment job reads `pulls/<n>` and
writes nothing unless the head commit is still the one it planned. The
comment names the planned commit. Scenario
`a-stale-run-does-not-overwrite-a-newer-comment`, task 4.5.

**S7. The guard let a safety downgrade through. Medium. Code. Kept.**
Turning `deletion_protection_enabled` off on the table is an update, not a
delete, so a pull request could remove the protection and a later one delete
the table. Turning off point-in-time recovery removes the table's backups in
the same way, and disabling the KMS key (`is_enabled`) makes everything
encrypted with it unreadable. Fix: for the table's
`deletion_protection_enabled`, the table's `point_in_time_recovery` `enabled`
(from `true` to `false`, or the block removed) and the key's `is_enabled`, a
change from `true` to `false` counts as a stateful destroy and needs the
label. This goes beyond requirement 5 as briefed, and is one clause of one
scenario. Not guarded, accepted: lowering a log group's `retention_in_days`
(loses old logs only) and changing a KMS key policy.
Scenario `turning-off-protection-counts-as-a-stateful-destroy`, task 3.3.

**S8. Fork detection and API path values. Low. Code.**
`head.repo` is null for a deleted fork. The fork check treats an empty or
differing head repository as a fork (fail closed). The pull request number and
comment id are checked as digits, and the actor login against a pattern,
before they go into an API path. Tasks 4.2, 4.3 and 4.5.

**S9. The guard and the approval are review aids. Accepted.**
A branch can edit `plan.yml` to drop the guard (D5). The enforcement that
protects the live resources is CD's `--release` gate and the CD roles'
permissions, which this change does not change. The label is not bound to a
digest (risk 2).

**S10. Checked and sound.** `permissions: {}` at the top; the plan jobs hold
`contents: read`, `id-token: write`, `issues: read` and `pull-requests: read`
and no write permission; the comment job holds only
`pull-requests: write`; checkouts use `persist-credentials: false`; no
`pull_request_target`; no artifact; actions are pinned with SHAs copied from
`drift.yml`; the approval uses `role_name`, fails closed and prints no actor
name; the comment is found by author as well as marker; `-var` values override
any `*.auto.tfvars` the pull request adds; a pull request token matches no
other role's trust; every value reaches `run` through `env`.

## Risks and open questions

The former risks 1 (required checks and the path filter) and 2 (the paths
missed `docs/slos.yaml`) are decided as D9 and D10.

1. **A skipped run must never replace a failed one.** A skipped job counts as
   a pass for a required check, and a later run for the same commit supplies
   the latest result. So no job is skipped by a label filter: every
   `labeled`/`unlabeled` event re-plans, and a fork pull request, or one that
   changes no relevant file, runs the jobs with their steps skipped, which
   reports green with the notice.
2. **The label approves whatever the plan holds at the time.** It stays on
   after later pushes, which can add more stateful deletes. The report shows
   the digest so a reviewer can see it change; binding approval to a digest
   would need the label to carry it and is left out.
3. **The ruleset `PUT` replaces the whole rule list.** The runbook command
   reads the ruleset and keeps every rule but `required_status_checks`. It is
   not run or tested here.
4. **Concurrency.** A new push cancels the running plan of the same pull
   request. `-lock=false` means a cancelled plan leaves no lock.
