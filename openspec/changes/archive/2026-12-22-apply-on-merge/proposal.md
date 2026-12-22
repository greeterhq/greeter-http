## Why

A pull request that changes the Terraform root is planned and gated by
`plan.yml`, merged, and then nothing applies it. Today the user applies the
change by hand from a clone, or it waits for the next release, whose CD plan
fails with `apply from main first (runbook)` on every line that is not the
function's update (`cd.yml`, release mode of `bin/tf-plan-check`). The reviewed
plan and the applied plan can drift apart, and a merge leaves `main` ahead of
stage and prod with no record of who applied what. This change applies a merged
pull request's Terraform to stage and then prod, only when the plan that runs at
merge is the plan that was reviewed.

## What Changes

- **New workflow `.github/workflows/apply.yml`.** It runs on `push` to `main`
  with the same relevant paths as `plan.yml`, and has no `workflow_dispatch`.
  Job `Apply (stage)` uses the GitHub environment `stage`. Job `Apply (prod)`
  uses the environment `prod` and needs the stage job, so prod's reviewers
  approve it after stage applied. Each job assumes the `vars.AWS_DEPLOY_ROLE_ARN`
  of its own environment, the role `cd.yml` already uses.
- **Merged pull request and tree checks.** The job runs only on the first
  attempt, finds the pull request merged into `main` whose `merge_commit_sha` is
  `github.sha`, and requires the tree of `github.sha` to equal the tree of that
  pull request's head commit, and `apply.yml` and the lock file to equal those of
  the commit before the merge. Otherwise it fails and applies nothing.
- **Tools from before the merge.** The gate tools and policies are checked out from
  `github.event.before` and only the Terraform root from `github.sha`, so a merge
  cannot change the gate that judges it (design.md S3).
- **The plan.** Made as `plan.yml` makes it (state's `release_tag`, that
  release's zip, `root_ref` set to `github.sha`), with `-lock-timeout=10m` and
  `-out tmp/<env>.tfplan`. Every plan output goes to files.
- **Three gates before any apply, in order:** `bin/tf-plan-check --pull-request`
  with the `allow-stateful-destroy` approval looked up again for the merged pull
  request; the conftest policy check as `plan.yml` runs it; a digest check
  against the `github-actions[bot]` plan comment of the pull request, which must
  name the pull request's head commit. An empty plan applies nothing.
- **The apply** is `terraform apply -input=false -lock-timeout=10m
  tmp/<env>.tfplan`. The log holds only `Error:` lines. The job summary names the
  environment, the pull request number and the digest.
- **Concurrency.** Group `apply-on-merge`, `cancel-in-progress: false`, not
  shared with `cd-deploy`.
- **`plan.yml` is not changed.** Its comment already starts with the marker and
  carries `Planned commit: <head sha>` and each environment's `plan-digest:`
  line (design.md D6).
- **Runbook.** A section "Apply on merge" in
  `docs/runbooks/adopt-terraform.md`: the gates, the approval of prod, and the
  recovery after a failed gate or digest mismatch.
- **Tests** for every requirement, listed in `tasks.md` group 1.

## Capabilities

### New Capabilities

- `apply-on-merge`: applies a merged pull request's Terraform to stage, then
  prod, behind the plan gates and a digest check against the reviewed plan.

### Modified Capabilities

None.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected, and no
  file under `lib/` changes. `greeter-infra-modules` is not touched.
- New files: `.github/workflows/apply.yml`, the tests, support file and stubs of
  `tasks.md` group 1, and this change's directory.
- Changed files: `docs/runbooks/adopt-terraform.md` (new section only).
- Not changed: `plan.yml`, `cd.yml`, `drift.yml`, `cost.yml`, `ci.yml`, `bin/`
  (all of it), `policy/`, the shared root, the greeter-http root, and anything
  under `lib/`.
- Existing specs that scan every workflow file (`security_ci_spec.rb`,
  `cost_token_spec.rb`, `workflow_secret_use_spec.rb`) will read `apply.yml`
  too. It must pass them without a change to those files (tasks 2.4).
- GitHub settings: none to change. The user confirmed that `stage` and `prod`
  hold `AWS_DEPLOY_ROLE_ARN` and allow deployments from `main` only, that `prod` has
  a required reviewer, and that `main-protection` requires both plan checks with a
  strict policy. The repository has one maintainer, so the prod approval is a
  deliberate pause, not a second person's review (design.md S8).
- A change the CD roles may not make fails at the apply, not at a gate. The fix
  is an IAM change in `infra/terraform/shared` (design.md D9).
- Nothing in AWS changes while this change is built, and the agent runs no
  command that reaches AWS.

## Non-goals

- No change to `cd.yml`, `plan.yml`, `drift.yml`, `bin/tf-plan-check`,
  `bin/install-conftest` or `policy/`.
- No apply of the shared root, and no apply on a schedule or by hand
  (`workflow_dispatch`).
- No automatic retry, re-run or rollback of an apply. Recovery is a new pull
  request (design.md D10).
- No widening of the CD roles. A change they cannot make is fixed in
  `infra/terraform/shared`, in its own change (design.md D9).
- No change to the HTTP or CLI contract.
