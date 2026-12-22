# Proposal

## Why

CD deploys a release as soon as ci.yml sends the `deploy-release` dispatch, whatever the rest of that CI run does. A release whose Contract Test fails, or whose run is cancelled, can reach stage and prod (issue #76). Release mode of the plan gate also passes any update of the Lambda function that leaves `role` alone, so a release tagged before a merged setting change (memory size, timeout, environment, layers) can revert that setting while it deploys code.

## What Changes

- `cd.yml`, `resolve` job: after the tag and commit are validated and before the outputs are written, find the `ci.yml` push run for the tag and commit, wait for it to complete (poll every 15 seconds, at most 15 minutes), and require conclusion `success`. The whole run counts, including Contract Test. Any other result stops the run with a fixed `::error::` message. `resolve` gains `actions: read` and a `timeout-minutes` longer than the wait.
- `bin/tf-plan-check --release`: a function update passes only when every known changed attribute is `source_code_hash`, `filename` or a provider-computed attribute, and every unknown attribute is provider-computed. Any other function change exits 1 with a line ending `: settings change only through apply on merge (runbook)`. The table rule and every other line are unchanged. Adoption, shared and pull request modes are unchanged.
- `bin/package-lambda`: each `PackageLambda::Failure` prints `Error: package-lambda: <message>` on stderr (exit 1), so the `Error:` filter in `plan.yml` and `apply.yml` shows the reason. The success line is unchanged.
- `docs/runbooks/adopt-terraform.md`: correct the "Releases" paragraph of "Apply on merge", and add what to do when CD stops at the CI check, with the exact dispatch command.
- Comments in `cd.yml` and `ci.yml` that no longer match are corrected. No job, step or permission of `ci.yml` changes.

No **BREAKING** change to the HTTP or CLI contract. A release whose CI run is red, or whose function settings differ from the applied state, is now refused where it was deployed before.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `acceptance-gated-release`: ADDED requirement that a release deploys only when its CI run succeeded.
- `terraform-deploy`: MODIFIED requirement "Release mode of the plan gate allows only release-safe changes" (function updates are limited to the code and provider-computed attributes).
- `terraform-cutover`: MODIFIED requirement "The Lambda package is built from the release artifact" (failure output form).

## Impact

- Repos: greeter-http only. greeter-core is not affected. No change to greeter-acceptance, greeter-infra-modules, the Terraform, the approval or `apply.yml`.
- Files: `.github/workflows/cd.yml` (resolve job and comments), `.github/workflows/ci.yml` (comments only), `bin/tf-plan-check`, `bin/package-lambda`, `docs/runbooks/adopt-terraform.md`, `README.md`, `docs/observability.md` (sentences that no longer match), new and changed files under `spec/`.
- Behavior: a release now takes up to 15 minutes longer to start deploying when CI is still running. `cd-deploy` is a serial concurrency group, so a second dispatch queues behind a waiting `resolve`.
- `restore-stage` gates its plan in release mode too. If an apply on merge changes a function setting while a release is in its gate, k6 or ZAP jobs, the restore plan fails its gate, nothing is applied, and stage stays on the failed release with the run red.

## Non-goals

- No change to the jobs of `ci.yml`, the prod approval, `apply.yml` or the Terraform.
- No release is cut and nothing is deployed by this change.
- No change to how the shared acceptance gate, k6 or ZAP decide.
- No automatic re-dispatch or automatic CI re-run when the CI check fails.
