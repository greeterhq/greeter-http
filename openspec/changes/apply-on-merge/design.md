## Context

See proposal.md for why. What exists today, read from the repository:

- `plan.yml` plans stage and prod on every pull request with the read-only plan
  role (no environment), keeps the plan and its JSON in `tmp/` on the runner,
  and writes one comment per pull request. The comment starts with the hidden
  marker `<!-- greeter-http-terraform-plan -->`, then the line
  `Planned commit: <head sha>`, then one `### Terraform plan (<env>)` section per
  environment holding the report of `bin/tf-plan-check --pull-request`, which ends
  with a `plan-digest: <sha256>` line and then the `policy:` lines. The comment is
  written only for the commit that is still the pull request's head. Nothing
  under `spec/` or `openspec/specs/` pins the `Planned commit:` line; the code
  does (the comment job). This change relies on it (D6).
- `bin/tf-plan-check --pull-request` prints the digest of the sorted
  `<address>\t<action>` pairs of every change that is not a no-op or a read. The
  digest of no change is the SHA-256 of the empty string,
  `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`. It does not
  cover attribute values.
- `root_ref` is only an output of the greeter-http root
  (`infra/terraform/greeter-http/outputs.tf`). No resource reads it, so a plan
  with `root_ref` set to the merge commit and a plan with the state's `root_ref`
  hold the same resource changes, and the digests are comparable.
- `cd.yml` deploys a release with the tools of `main` and the root of the
  release commit, one environment at a time, with the environment's
  `AWS_DEPLOY_ROLE_ARN` (stage: `greeter-http-cd-stage`, prod:
  `greeter-http-cd-deploy`). Each CD role trusts only its environment's OIDC
  subject (`infra/terraform/shared`, `cd_stage_subjects` and `cd_prod_subjects`).
  `cd.yml` plans in release mode, which passes only the function's update and the
  table's deletion protection, and fails everything else with
  `apply from main first (runbook)`. This change is that "apply from main".
- Confirmed by the user, and not open questions: the environments `stage` and
  `prod` each hold `AWS_DEPLOY_ROLE_ARN` and allow deployments from `main` only;
  `prod` has a required reviewer; the ruleset `main-protection` requires both plan
  checks with `strict_required_status_checks_policy: true`, so a pull request must
  be up to date with `main` to merge.
- One person maintains this repository. That person opens, merges and approves.

## Goals / Non-Goals

**Goals:** a merged Terraform change reaches stage and then prod with no
hand-run apply, and only when the plan applied is the plan that was reviewed.
Every failure applies nothing and leaves a fixed message.

**Non-Goals:** see proposal.md. Also out of scope: making the digest cover
attribute values (D6 and Risks), and any change to what the CD roles may do
(D9).

## Decisions

### D1. Trigger: push to main, the paths of plan.yml, no dispatch

`apply.yml` has `on: push: branches: [main]` and a `paths` list equal to the
relevant paths of `plan.yml`. `plan.yml` has no `paths` key on its trigger. Its
filter is the `RELEVANT_PATHS` list of the relevance step: `infra/terraform/greeter-http/`
(a prefix), `bin/tf-plan-check`, `bin/package-lambda`, `.github/workflows/plan.yml`
and `docs/slos.yaml`. `apply.yml` carries the same five entries, the prefix written
`infra/terraform/greeter-http/**`. `.github/workflows/apply.yml` is not in the list,
because the list must be the same as `plan.yml`'s, so a merge that changes only
`apply.yml` applies nothing. There is no `workflow_dispatch`: every run
must be tied to a merged, reviewed pull request (D3, D4), and a manual run has no
merge to tie to. A merge that matches the paths but changes no
resource (for example only `docs/slos.yaml`) ends in the empty-plan notice (D6).

### D2. Two jobs, two environments, four permissions

`Apply (stage)` has `environment: stage`. `Apply (prod)` has `environment: prod`
and `needs: [apply-stage]`, so it starts only after stage succeeded, and waits for
the reviewers of the `prod` environment. Each job's credentials step uses
`role-to-assume: ${{ vars.AWS_DEPLOY_ROLE_ARN }}`, read from the job's own
environment, as `cd.yml` does. The workflow sets `permissions` once, to exactly
`contents: read`, `id-token: write`, `pull-requests: read` and `issues: read`, and
no job sets its own, so both jobs hold exactly those four. `contents: read`
is for the checkout and the release download, `id-token: write` for OIDC,
`pull-requests: read` for the pull request lookup and `issues: read` for the
label, its events and the plan comment. Actions are pinned with the SHAs and
version comments of `plan.yml`. Every `actions/checkout` has
`persist-credentials: false`. There are two checkouts, as `plan.yml` and `cd.yml`
have: the tools (`bin/`, `policy/`, `.github/`) come from `github.event.before`,
the tip of `main` before this merge, checked out into the workspace root, and the
Terraform root comes from `github.sha`, checked out into `merge/`. A merge
therefore cannot change the gate that judges its own plan (`cd.yml` states the
same rule for a release). D4 shows the root's tree is the pull request's. The
step checks `github.event.before` is 40 lowercase hex characters and not all
zeros, and fails with a fixed message that does not print it otherwise. That check
comes before both checkouts. The checkout into the workspace root comes before the
checkout into `merge/`, because a checkout into the root cleans it and would delete
`merge/`; both come before the lookup and tree steps. See Security considerations, S3.

### D3. The merged pull request

`gh api repos/${REPO}/commits/${GITHUB_SHA}/pulls` lists the pull requests that
contain the commit, paginated. The step keeps those with `merged_at` set,
`base.ref == "main"` and `merge_commit_sha == github.sha`, and requires exactly
one. It first requires `github.run_attempt` to be `1`; a re-run prints a fixed
`::error::` line and exits 1 before it calls `gh`. **Retry.** GitHub may not list
the pull request for a new merge commit at once, and a re-run is not allowed, so
the lookup tries up to 5 times, 10 seconds apart (`sleep 10` between tries, none
after the last). A try that succeeds and lists no match is retried. A `gh`
failure uses up a try and is retried. More than one match fails at once, without
a retry. After the fifth try with no single match the step prints a fixed
`::error::` line and exits 1. Another base, a push with no pull request and an API
failure that lasts all five tries end the same way, before any AWS credentials
exist. The base and attempt checks and the retry are additions to the decision as
given; see S2 and S6. The retry costs at most 40 seconds of runner time. The number must match `^[0-9]+$` and the head SHA
`^[0-9a-f]{40}$`, as `plan.yml` checks them, before they reach `$GITHUB_OUTPUT`.
The repository's allowed merge methods are not read here: any method passes when
the commit lookup and D4 hold. Fork pull requests get no plan comment (`plan.yml`), so they fail at D6.

### D4. Tree equality

The job reads the tree SHA of `github.sha` and of the pull request's head with
`gh api repos/${REPO}/git/commits/<sha> --jq .tree.sha`, so no history or extra
fetch is needed (a squash merge's head commit is not in `main`'s history). Both
must match `^[0-9a-f]{40}$` and be equal. On a mismatch the message is fixed and
holds neither SHA. The same step compares `.github/workflows/apply.yml` and
`infra/terraform/greeter-http/.terraform.lock.hcl` of `merge/` with those of the
tools checkout (`github.event.before`) with `cmp`, and fails when either differs or
is missing (S3). This proves the code that runs is the code that was reviewed
and planned: a pull request that was not up to date with `main` when merged, a
conflict resolution made in the merge, or a squash that dropped a file all
change the tree. With the strict ruleset a clean merge has the head's tree.

### D5. The plan

As `plan.yml` makes it, with the tools from the workspace root and the root from
`merge/`: `terraform -chdir=merge/infra/terraform/greeter-http init
-backend-config=backend/<env>.hcl -lockfile=readonly -input=false`; read
`release_tag` with `terraform -chdir=merge/infra/terraform/greeter-http output -raw release_tag`
and check it is `vX.Y.Z` (a failure prints a fixed message with no value);
`bin/package-lambda "${TAG}" tmp/lambda-release.zip`; then
`terraform -chdir=merge/infra/terraform/greeter-http plan -lock-timeout=10m -input=false -no-color -var-file=<env>.tfvars -var lambda_zip=... -var release_tag=<tag> -var root_ref=<github.sha> -out "${GITHUB_WORKSPACE}/tmp/<env>.tfplan"`
and `terraform -chdir=merge/infra/terraform/greeter-http show -json "${GITHUB_WORKSPACE}/tmp/<env>.tfplan"`
to `tmp/plan-<env>.json`. Every `terraform` command in this change runs with
`-chdir=merge/infra/terraform/greeter-http`, never the tools checkout's copy of the
root, because the tools checkout is `github.event.before`, an older tree. Stdout and stderr of every
Terraform and `bin/` command here, init, state read and package included, go to
files under `tmp/`. On failure the log gets only the `Error:` lines, with each ARN
and each run of 12 digits replaced by `REDACTED` (S5), cut to 300 characters,
between `::stop-commands::<token>` markers with a token made at run time, and a
fixed `::error::`. The plan takes the lock (`plan.yml` uses
`-lock=false` because it is read-only; this plan is applied, so a lock held by CD
or a local apply makes it wait up to 10 minutes). `root_ref` is `github.sha`,
not the state's value, because state records which commit's root was applied
(drift detection reads it).

### D6. The gates, in order, all before any apply

1. **Stateful-destroy gate.** The approval lookup of `plan.yml`, again, for the
   merged pull request number: the label `allow-stateful-destroy` must be on the
   pull request and last added by an actor whose permission is `admin` or
   `maintain`, at a time not after the pull request's `merged_at` (S4). Every
   lookup failure means not approved. Then
   `bin/tf-plan-check --pull-request [--allow-stateful-destroy] tmp/plan-<env>.json`
   with stdout and stderr to files; the summary gets the report in a fenced block,
   as `plan.yml` does. A failure prints a fixed `::error::` line and stops the job.
2. **Policy check.** The conftest step of `plan.yml`, unchanged in command: the
   binary from `bin/install-conftest` (run before AWS credentials), the policies
   of `policy/plan` of the tools checkout (`github.event.before`), `env -i` with only `PATH`, `HOME` and
   `XDG_DATA_HOME`, output only to `tmp/policy-<env>.*`. The copied step's `run`
   body is the one in `plan.yml` and exits 0 on a denial and on an error, as there,
   writing only `tmp/policy-<env>.txt`. A separate step right after it classifies
   that file by the same rule as `plan.yml`'s gate (a regular file that is exactly
   `policy: pass`, or only `policy: <rule-id>: <address>` lines, or exactly
   `policy: error`; anything else, or no file, is `policy: error`), writes the
   `policy:` lines to the summary, and fails the job with a fixed `::error::` line
   on anything but `policy: pass`. It does not run when step 1 failed.

The order of steps is therefore: the approval lookup, the stateful-destroy gate
(`bin/tf-plan-check`), the policy step, the policy result step, the digest check, the
empty-plan check, the apply, and the summary line.
3. **Digest check.** `gh api --paginate repos/${REPO}/issues/<n>/comments` for
   the comment by `github-actions[bot]` that starts with
   `<!-- greeter-http-terraform-plan -->` (the one `plan.yml` updates); exactly one
   must exist (S1). It passes only when the comment holds the line `Planned commit: <head sha>` with
   the head SHA of D3, and the `### Terraform plan (<env>)` section holds a
   `plan-digest: <64 hex>` line equal to the `plan-digest:` of this job's report.
   A section that says no plan ran or that the plan failed has no digest and
   fails. A missing comment, another author, a malformed digest or a failed
   lookup all fail with a fixed message that names no digest.

**The head SHA already is in the comment.** `plan.yml`'s comment job writes
`Planned commit: <HEAD_SHA>` and writes nothing for a commit that is no longer the
head, so the line names the last head that was planned. `plan.yml` therefore needs
no change. Because no existing test or spec pins that line, a new example in
`apply_workflow_spec.rb` reads the comment job of `plan.yml` and checks that it
writes the marker, `Planned commit: ` followed by the head SHA, and the section
headings `### Terraform plan (<env>)`. A later edit of `plan.yml` that breaks the
format then fails a test here, and this change edits no existing test.

**Empty plan.** After the three gates, a plan whose digest is the digest of no
change (see Context) writes the notice
`Apply (<env>): the plan is empty, nothing is applied.` to the summary and ends the
job with success, so prod still runs. I put the empty-plan check after the digest
check, as the order in the task lists them: a merge whose plan is empty but whose
comment digest is not (someone applied the change by hand before the merge) fails
and applies nothing in both environments. That is conservative; D10's recovery
covers it.

**What the digest proves.** The set of addresses and actions of the merge plan is
the set that was reviewed. Attribute values are not in it. The code is tied to the
review by D4, and the merge plan itself passes the stateful-destroy gate and the
policy check. See Risks.

### D7. The apply and the summary

`terraform -chdir=merge/infra/terraform/greeter-http apply -input=false -lock-timeout=10m
"${GITHUB_WORKSPACE}/tmp/<env>.tfplan"` with stdout and stderr to
`tmp/apply-<env>.txt`. On failure the log gets only `Error:` lines, cut and fenced
as in D5, and a fixed `::error::`. After a successful apply the job summary gets
one line: `Applied <env>: pull request #<number>, plan-digest <digest>.` The line
holds an environment name, a validated number and a validated digest, and no
other text from the plan.

### D8. Concurrency

`concurrency: { group: apply-on-merge, cancel-in-progress: false }`. It is not
`cd-deploy`: a CD run holds `cd-deploy` through the acceptance, k6 and ZAP jobs
and the prod approval, and sharing the group would let a merge wait behind a
release, or let a pending apply replace a pending deploy. `drift.yml` does the same
for the same reason. A running apply is never cancelled.

GitHub keeps one running and at most one pending run per group; a newer pending run
replaces the older pending one. **Replacing a pending apply is safe**, because a
run never applies anything but its own `github.sha` tree and always plans against
the current state:

- Merge 1 is pending and merge 2 arrives. The ruleset is strict, so pull request 2
  was up to date with `main` and its head holds merge 1's change. Run 2's plan then
  holds both changes. Its tree equals pull request 2's head tree (D4), and its
  digest equals the digest in pull request 2's comment when state still lacks
  merge 1's change, as it did when pull request 2 was last planned. Merge 1's
  change is applied by run 2, and it was reviewed in pull request 2's plan.
- If the state changed between pull request 2's last plan and run 2 (a hand
  apply, a CD run, or run 1 having applied after all), run 2's plan differs from
  the comment, the digest check fails, and nothing is applied. D10 is the recovery.
- If the pull request was not up to date, D4 fails first.

A run waiting for the prod approval is running, not pending, so it holds the
group: later merges queue behind it until the reviewer approves or rejects. See Risks.

**A pull request planned during an earlier apply.** A Terraform pull request whose
last plan ran while an earlier apply was still running, or waiting for the prod
approval, was planned against state that lacked that apply. After the earlier apply
finishes, state holds it, the merge plan no longer matches the comment, and the
digest check fails after the merge, applying nothing. The runbook therefore tells
the maintainer to let the earlier apply finish, then update the pull request's
branch so `plan.yml` plans it again against the new state, and only then merge.

### D9. A change the CD roles lack permission for fails at the apply

The CD roles are scoped to what CD does (the function's update, the table's
protection, and reads for a plan). A merged change to another resource (an alarm,
an API route, a log group) passes the gates, which do not read IAM, and fails at
the apply with an `AccessDenied` in the `Error:` lines. Nothing in the gates
predicts it, and `terraform apply` applies resources in order, so a partial apply
is possible. The fix is an IAM change to `infra/terraform/shared/policies/cd-deploy-stage.json` and
`cd-deploy-prod.json`, applied from the shared root as "Apply a change to the CD
policies" in the runbook says, in its own pull request before the change that
needs it, or after it with the recovery of D10. This change does not widen the roles.

### D10. Recovery

After a digest mismatch or a failed gate nothing is applied, because the apply
step comes after every gate and the saved plan is never reused. A merged change that
did not apply is applied by the next merge of a pull request that touches the
relevant paths, because that run plans the whole tree of `main`. The pull request
can be a comment-only change in `infra/terraform/greeter-http/main.tf`. Its own plan,
made against the real state, also holds the unapplied change, so its comment digest
equals the merge plan's digest when nothing else changed state. No command applies it by
hand, and there is no `workflow_dispatch` (D1). If prod failed after stage applied,
stage and prod differ until the new merge applies both. The runbook section "Apply on
merge" says this, covers the gates and the approval of prod, and lists the checks the
user makes in GitHub (`gh` commands the user runs; the agent runs none).

### D11. Open question answered: which root, and a tag that predates an applied merge

Read from `cd.yml`:

- **`deploy-stage` and `deploy-prod`** check out the release commit
  (`needs.resolve.outputs.sha`) into `release/` and plan `release/infra/terraform/greeter-http`
  with `release_tag` the dispatched tag and `root_ref` that commit. The tools
  come from `main` (the first checkout).
- **`restore-stage`** checks out the same failed release commit into `release/`
  (not the good release's), reads the last good tag from the stage ledger
  (`bin/last-good-release`), packages that tag's zip, and plans
  `release/infra/terraform/greeter-http` with `release_tag` the good tag and
  `root_ref` the failed release's commit. The comment in `cd.yml` gives the reason:
  the good release's root may predate `release_tag`, so only the function's code
  goes back.
- **A release plan** therefore uses the root of the tag's commit, never `main`'s.

If a release tag predates an infrastructure merge that has since been applied,
the tag's root lacks that change while state holds it. The release plan reads
that as a revert: an update, replace or delete of the merged change. Release mode
(`bin/tf-plan-check --release`) fails anything but the function's update and the
table's deletion protection, so `deploy-stage` fails at its gate and applies
nothing, and prod is never reached. The message printed ends
`apply from main first (runbook)`, which is misleading here: applying from `main`
is already done. The way out is a new tag cut from a commit that holds the merge
(fix forward, as "Fixing a bad release" says; tags are immutable). The same holds
for `restore-stage` if an apply-on-merge ran while the failed release was in its
gate, k6 or ZAP jobs: the restore plan, made from the failed release's older root,
fails its gate, applies nothing, and stage stays on the failed release with the run
red. `apply.yml` and `cd.yml` use different concurrency groups (D8), so this
overlap is possible. The order the runbook states, merge and apply the
infrastructure change, then tag, avoids it, and `cd.yml` is not changed.

## Security considerations

The repository is public, and `apply.yml` runs with the CD roles, which can change
stage and prod. Reviewed against the artifacts and the existing `plan.yml`,
`cd.yml` and `drift.yml`. Each finding says what it is, what the
design does about it, and which task builds it. Findings S1 to S7 change code or
tests; S8 records the confirmed GitHub settings and the accepted risk of one
maintainer.

### S1. A forged or edited plan comment

**Who can write it.** The digest check trusts a comment whose author is
`github-actions[bot]` and whose body starts with the marker. That author is not
one workflow: it is the `GITHUB_TOKEN` of any workflow run in this repository. A
`pull_request` run uses the workflow files of the pull request, so a branch that
edits `plan.yml`'s comment job (or adds a workflow) can post a comment as
`github-actions[bot]` with the marker, any `Planned commit:` line and any digest.
I did not verify who may edit another user's comment through GitHub's settings, and
the design does not depend on it. A user without write access cannot post as the
bot.

**What a forged comment gains.** Only the digest check reads the comment. The merge
plan, the stateful-destroy gate and the policy check are computed fresh in
`apply.yml` from the tools of `github.event.before` (S3), and the code is tied to
the reviewed head by the tree check (D4). A forged comment can therefore make the
digest check pass for a plan nobody reviewed in the comment, but it cannot change
what the gates judge or which code runs. Whoever can forge it has write access and
can also alter the pull request, so the boundary is write access to the repository,
the same boundary as plan-on-pull-request. The digest check guards against
accident and stale plans, not against a writer. With one maintainer, the writer
is that maintainer (S8). Stated in the runbook.

**Mitigations (code):**
- Exactly one comment may match author and marker. Zero or two or more fail with a
  fixed message, so a second marker comment cannot shadow the real one. (tasks 2.3)
- The comment is read as data: its body goes through `jq` into variables, never into
  a `run` body through `${{ }}`, never into `$GITHUB_OUTPUT` unvalidated, and is
  never printed. The `Planned commit:` value must match `^[0-9a-f]{40}$`, the section
  is found by its exact heading, and the section must hold exactly one
  `plan-digest: <64 hex>` line. A section with two digest lines, or one inside text
  that is not the fenced report, fails. (tasks 2.3)

### S2. A push to main that came from no pull request

A direct push by an actor who bypasses the ruleset, or a merge into another branch
later fast-forwarded into `main`, would otherwise reach the apply. `commits/<sha>/pulls`
also lists open and closed pull requests that merely contain the commit. The lookup
therefore keeps only a pull request that is merged, whose base is `main`, and whose
`merge_commit_sha` equals `github.sha`, and requires exactly one. A push with no such
pull request prints a fixed error and applies nothing, before any credentials exist.
The base check is new (D3 as given did not name it). (tasks 2.2)

A merge queue is not used here. If one is turned on, its merge commit has no
`merge_commit_sha` match and every run fails closed. The runbook says so.

### S3. A merge that changes the gate that judges it

`apply.yml` runs the workflow file of the pushed commit, and a plain checkout of
`github.sha` would also run `bin/tf-plan-check`, `bin/package-lambda`,
`bin/install-conftest` and `policy/plan` from that commit, with the CD role's
credentials in the environment. A pull request that edits a gate would then be
judged by its own edit. The pull request's plan ran with the tools of its base, so the
comment would not show the change either. The design therefore takes the tools and
policies from `github.event.before` (D2) and only the Terraform root from
`github.sha`. A change to a tool or a policy takes effect from the next merge.

Two files cannot come from `before`: `apply.yml` is the running workflow, and the
lock file chooses the provider binaries `init` downloads and runs with credentials.
The tree check compares both with `before` and fails when either differs. A merge
that changes either one applies nothing, and the recovery is D10 (change them in a pull request on their own, then a second
pull request that touches the Terraform). A merge that changes only `apply.yml` is not
a relevant path and runs nothing. `plan.yml` already fails a plan for a changed lock
file, so such a merge has no usable plan comment anyway; the explicit check gives a
clear message and does not rely on that. (tasks 2.2)

Remaining: a pull request that edits `apply.yml` and a Terraform file together is
stopped by the comparison. A pull request that edits `plan.yml` is not stopped by
anything in this change: its plan comment is the thing it can forge (S1), and with
one maintainer no second person reviews it (S8).

### S4. A label added after the last plan

The label `allow-stateful-destroy` approves every stateful destroy of the plan, for
the whole pull request, and stays when the author pushes again. That is the behavior
of `plan.yml` and this change does not change it. What this change adds is a time
bound: the approval counts only when the last `labeled` event of the label is not
later than the pull request's `merged_at`. Without the bound, an admin could add the
label after the merge, while the run is queued or while prod waits for reviewers, and
the lookup, which runs in each job, would approve prod but not stage, or approve a
run nobody reviewed with the label in mind. With it, a label added after the merge
is ignored, the gate fails closed, and D10's recovery applies. A label added before
the merge but after the last plan is accepted: `plan.yml` re-plans on `labeled`, the
comment then shows the report, and the merge plan is judged again. All lookup
failures still mean not approved. (tasks 2.2)

Accepted, not changed: a label added before a later push approves destroys the
reviewer of the label never saw. Fixing it needs `plan.yml` to remove the label on
`synchronize`, which is out of scope here. The prod reviewers see the stage job's
summary with the gate report before they approve prod.

### S5. What apply.yml prints in a public repository

The log, the job summaries and the deployment pages are public. Findings:

- **Terraform's normal apply output** lists resource names, ids and attribute values.
  It goes only to `tmp/apply-<env>.txt` (D7). The summary line holds the environment,
  a validated number and a digest, and nothing else from the plan.
- **`AccessDenied` is the expected failure (D9).** Its `Error:` line names the
  assumed-role ARN with the AWS account id, and often the resource ARN. The `plan.yml`
  filter would print it. The design replaces every `arn:aws...` string and every run
  of 12 digits in a printed `Error:` line with `REDACTED` before the 300-character cut.
  (tasks 2.3)
- **`terraform init`, `output` and `bin/package-lambda`** print to the log in
  `plan.yml`, and an init or backend failure under the CD role names the role and
  the state bucket. In `apply.yml` they go to files too and fail with a fixed message
  or the same filtered `Error:` lines. (tasks 2.3)
- **`gh` failures** print the API's JSON, which can hold URLs and ids. Every `gh`
  call writes stderr to a file and the step prints a fixed message. (tasks 2.2)
- **State lock errors** print `Who: user@host`; the filter keeps only the line that
  starts with `Error:`, which does not hold it.
- **Gate and policy output** is the same as in the plan comment: addresses, actions,
  attribute names and `policy:` lines, in a fenced block, and the digest, which is a
  hash of addresses and actions. No value.
- **No artifact is uploaded**, and no `TF_LOG` or `set -x` is used. A re-run with
  debug logging prints step environments; the environment holds no secret except
  the masked `GH_TOKEN`. A test checks that no `run` body sets `-x` or `TF_LOG`.
  (tasks 1.3)
- The plan file and JSON stay on the runner, which GitHub discards.

### S6. A re-run, or a run for an old commit

A re-run (`run_attempt` above 1) of a run for an older merge checks out the older
tree and plans it against state that already holds newer merges. The digest check
does not always catch this: if a later merge changed a value in a resource that the
older pull request also updated, the revert has the same address and action, so the
digest matches the old comment. Re-running would silently undo the newer change, with
the stateful gates passing. The design makes the first attempt the only one that
applies (D3). Recovery stays D10. A run that waits behind another one in the
`apply-on-merge` group is not a re-run and keeps its own tree, and runs in arrival
order; D8 explains why a replaced pending run is safe. (tasks 2.2)

### S7. A stale comment

The comment names the last head that was planned and is written only if that head is
still the pull request's head. It can still be stale: the last plan run may have
failed, been cancelled by a newer push, or written no comment, and then the
comment names an older head or says the plan failed. The digest check compares
`Planned commit:` with the pull request's final head from the lookup of D3, so every
such case fails closed and applies nothing. A comment for the right head can still
hold a digest made against older state; then the merge plan differs and the digest
check fails (D8). With `strict_required_status_checks_policy` off, a head that is
behind `main` fails the tree check (D4). None of these needs a code decision beyond
the exact comparison already in D6.

### S8. The GitHub settings, and the risk that stays

**Confirmed settings (not tasks).** The user confirmed that the environments `stage`
and `prod` each hold `AWS_DEPLOY_ROLE_ARN` and allow deployments from `main` only,
that `prod` has a required reviewer, and that `main-protection` requires both plan
checks with `strict_required_status_checks_policy: true`. The deployment branch
policy matters here: each CD role trusts only its environment's subject, so without
it any branch workflow that declares `environment: stage` could obtain the role's
token. The design relies on these three and lists none of them as still to be set.

**Accepted risk: one person opens, merges and approves.** This repository has one
maintainer. Three consequences are accepted:

- The prod approval is a deliberate pause, not a second person's review. The
  maintainer who merged the change approves its prod apply, after seeing the stage
  job's summary. It gives time to stop a run; it does not check the maintainer.
- No second person reviews a change to `.github/workflows/`, `bin/`, `policy/` or
  `plan.yml`. The tools-from-before design (S3) and the tree and file checks stop a
  merge from changing the gate that judges it in the same run, but the maintainer can
  still change a gate in one merge and use it in the next. `stage` has no reviewer: a
  merge to `main` applies to stage as soon as the gates pass.
- "Prevent self-review" on `prod` would block every prod apply of the maintainer's
  own merge, and a required review rule (a ruleset or CODEOWNERS entry for
  `.github/workflows/`, `bin/` and `policy/`) would block every pull request. Both stay
  off while there is one maintainer. **Turn both on when a second maintainer joins.**
  The runbook says this and why.

Write access to the repository stays as small as it is: a writer can forge the plan
comment (S1) and edit `plan.yml`.

## Risks / Trade-offs

- [The digest covers addresses and actions, not values] If state drifts between
  the pull request's last plan and the merge so that an attribute value in the
  plan differs but the address and action do not, the digest still matches. The
  code cannot differ (D4), and the merge plan passes both gates itself, so the
  residual case is a value that comes from state or the environment, not from the
  reviewed code. Mitigation: drift detection runs nightly. Putting values in the
  digest would need a change to `bin/tf-plan-check`, which this change does not
  touch.
- [A prod approval holds the group] Later merges queue behind a run waiting for
  review, one at a time, and a newer pending run replaces an older one (D8).
  Mitigation: the reviewer approves or rejects; a rejection fails the run and
  frees the group. A pull request planned during that wait can fail its digest check
  after it merges (D8); the runbook says to wait, update the branch, and merge
  after the new plan. A rejected prod after an applied stage leaves them different
  until the next merge (D10).
- [A partial apply] `terraform apply` can fail midway (D9). The next merge's
  plan starts from the real state, and the gates run again.
- [A fixed digest line is read from a comment] The comment is filtered by author
  `github-actions[bot]`. A user without write access cannot forge it, but a
  workflow on a branch of this repository can post as the bot (S1); the boundary
  is write access, as in plan-on-pull-request.
- [Overlap with CD] Apply and CD use different groups (D8, D11), so a release
  in flight can see its plan fail its gate after a merge applied. It fails safe.
- [The conftest step is copied] `apply.yml` repeats the policy step of
  `plan.yml`, because a workflow cannot share a step with another file here and
  `cd.yml` and `plan.yml` do the same with each other's steps. A test pins the
  `run` body of `apply.yml`'s policy step against `plan.yml`'s, so they cannot
  drift apart.

## Migration Plan

1. Archive the change on this branch, in the same pull request, then merge. `apply.yml` runs on the next merge to `main` that touches a
   relevant path, so the merge of this change itself triggers a run only if it
   touches one: it adds `docs/runbooks/` and `.github/workflows/apply.yml`, which
   are not relevant paths, so no run starts.
2. No GitHub setting has to change: the environments, their variable and the
   `prod` reviewer, and the ruleset are in place (Context, S8).
3. Rollback: delete `apply.yml`. Nothing else depends on it, and no state or AWS
   resource is created by this change.

## Open Questions

None. The environment settings and the ruleset were open assumptions; the user
confirmed them (Context, S8).
