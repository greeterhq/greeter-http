# Design

## Context

See proposal.md for the motivation. Facts read from the repository:

- `cd.yml` runs on `repository_dispatch` `deploy-release`. Its `resolve` job has one step (`id: resolve`) that checks the tag against `^v[0-9]+\.[0-9]+\.[0-9]+$`, reads the commit with `gh api repos/${REPO}/commits/${TAG}`, compares it with `main` (`identical` or `behind`), and only then writes `tag` and `sha` to `$GITHUB_OUTPUT`. `resolve` has `contents: read` and no `timeout-minutes`.
- Every other job reaches `resolve` through `needs` (`restore-stage` and `record-restore` through `deploy-stage` or `restore-stage`). `spec/workflows/cd_workflow_spec.rb` asserts this closure.
- `ci.yml` sends the dispatch as the last step of its `release` job, which needs `perf`, `functional`, `spec-gate` and `security`. `contract` (Contract Test) is not a `release` dependency, so CD can start while it still runs, or after it failed.
- `bin/tf-plan-check --release` (`TfPlanCheckRelease`) passes a function update unless `role` is changed or unknown (`function_safe?`). Unknown attributes other than `role` are not shown.
- `bin/package-lambda` prints `package-lambda: <message>` on failure. `plan.yml` and `apply.yml` keep only lines matching `^(│ )?Error:`, so the reason is lost today.

## Goals / Non-Goals

**Goals:** a release deploys only when its CI run concluded `success`; a release changes only the function's code; a packaging failure shows its reason in the plan and apply logs.

**Non-Goals:** see proposal.md. Also: no polling for a CI run that does not exist yet, and no change to `restore-stage`'s own steps.

## Decisions

### D1. CI check in the `resolve` step

The check goes into the existing step script, after the `compare/main...` case and before the `printf ... >> "$GITHUB_OUTPUT"` line. One step means no output exists before the check passes, and the existing example that compares the position of `compare/main...` with `GITHUB_OUTPUT` keeps working.

Query, one call per poll (the tag is already validated, so it is safe in the URL):

```text
gh api "repos/${REPO}/actions/workflows/ci.yml/runs?event=push&branch=${TAG}&head_sha=${sha}&per_page=100" \
  --jq '.workflow_runs[] | [.id, (.path // "-"), (.event // "-"), (.head_branch // "-"), (.head_sha // "-"), (.status // "-"), (.conclusion // "-"), .created_at] | @tsv' 2>/dev/null
```

`--jq` only projects each run to one tab-separated row; null becomes `-` so no field is empty. The selection is done in bash, so a stubbed `gh` that prints rows exercises the real checks: a row counts only when `path` is `.github/workflows/ci.yml`, `event` is `push`, `head_branch` equals the tag and `head_sha` equals the commit, compared as exact strings. Of the rows that count, the newest by `created_at` wins (ties: the larger `id`). `gh` stderr is discarded so an API error text cannot reach the log, and no value from a row is printed.

Loop, with `waited=0` and `start=$SECONDS`:

1. Call `gh`. On failure, remember "API failure" and go to step 4.
2. No counting row: stop at once with the not-found message. The run that sent the dispatch, or the run the operator re-ran, exists before CD starts, so waiting for it to appear would only hide a wrong tag or a wrong filter.
3. Counting row with `status` `completed`: pass when `conclusion` is `success`, else stop with the did-not-succeed message. Any other status (`queued`, `in_progress`, `waiting`, `requested`, `pending`) goes to step 4.
4. When `waited` is 900 or `SECONDS - start` is 900 or more, stop: with the could-not-read message if the last call failed, else with the did-not-finish message. Otherwise `sleep 15`, add 15 to `waited`, go to step 1.

`waited` counts the sleeps, so a stubbed `sleep` ends the loop after 60 sleeps (61 queries) without waiting. `SECONDS` caps the real time when the API calls themselves are slow. A failed call is therefore retried every 15 seconds inside the same 15 minutes.

Fixed messages (none holds API text, the tag or the commit, and none contains the word `tag` or `main`, which two existing examples forbid on `::` lines):

- `::error::the CI run of this release was not found`
- `::error::the CI run of this release did not succeed`
- `::error::the CI run of this release did not finish in 15 minutes`
- `::error::could not read the CI run of this release`

Permissions and time: `resolve` gets `contents: read` and `actions: read`, nothing else. `timeout-minutes: 20` (15 minutes of waiting plus the time of the API calls). No other job changes. The whole run is judged, so Contract Test counts. The wait ends when the run completes, which happens seconds after the dispatch step because that step is the last of `release`.

Alternatives considered:

- Check only the `release` job, or list jobs: rejected, the goal is the whole run.
- A separate step or job for the check: a job would have to be added to every `needs`, a later step would run after the outputs exist. The same step is the smallest change.
- `jq` in the step to select the run: needs `jq` in the tests and hides the checks from a stub.
- Wait for the run to appear: rejected (step 2).

Cost: `resolve` holds the `cd-deploy` concurrency group for up to 15 minutes, so a second dispatch queues behind it. That is the intent of the group (`cancel-in-progress: false`).

### D2. Release mode of `bin/tf-plan-check`

For `aws_lambda_function` in `TfPlanCheckRelease`:

- `CODE = source_code_hash, filename`.
- `COMPUTED = arn, invoke_arn, last_modified, qualified_arn, qualified_invoke_arn, response_streaming_invoke_arn, signing_job_arn, signing_profile_version_arn, source_code_size, version, code_sha256` (aws provider 6.75.0).
- Not allowed = known changed attributes outside `CODE + COMPUTED`, plus unknown attributes outside `COMPUTED`. The update passes when that set is empty; otherwise one stderr line: `<address>: update <known names>, <unknown names with " (known after apply)">: settings change only through apply on merge (runbook)`. This covers `role`, which was a special case before.
- The pass line on stdout is unchanged in form: `plan-check: <address>: update <known changed names>`.

**A known change of a computed attribute.** It passes, like an unknown one, and its name is listed on the pass line with the other changed attributes. Reason: these attributes are values the provider recalculates from the code (`source_code_size`, `code_sha256`) or from the publish (`version`, `last_modified`, ARNs), and no setting an operator controls is among them. A plan that changes only computed attributes, with no `source_code_hash` or `filename`, also passes: it changes no setting, so nothing is applied that a setting change could ride on. An unknown `source_code_hash` or `filename` is not computed by the provider (Terraform computes them from the zip), so it fails and is named with `(known after apply)`.

Everything else in release mode stays: the table rule, the `apply from main first (runbook)` hint on other resources, no plan value printed, the summary lines. Adoption, shared and pull request modes are not touched. The header comment of the script is rewritten for the new rule (it says "do not include role").

**Effect on `restore-stage`.** `restore-stage` plans the failed release's root with the last good zip and gates that plan in release mode. If an apply on merge changed a function setting after the release's root was cut and before the restore plan, the plan reverts that setting, the gate exits 1, nothing is applied, and stage stays on the failed release with the run red. The same happens to a `deploy-stage` or `deploy-prod` of a tag cut before the merged setting. No code in `cd.yml` changes for this. The runbook says so.

Alternative considered: allow the setting back in a restore. Rejected: it would apply a revert of a reviewed setting from CD.

### D3. `bin/package-lambda`

The `rescue PackageLambda::Failure` branch prints `Error: package-lambda: <message>` instead of `package-lambda: <message>`; exit 1. The usage line (exit 2), the success line and the module are unchanged. `plan.yml` and `apply.yml` already show lines starting `Error:` (and cut them to 300 characters), so neither is edited. A new example runs the filter pattern read from both workflows over a real failure.

### D4. Runbook and comments

- "Apply on merge", "Releases": remove "which is misleading here" and "`cd.yml` is not changed"; say that a tag cut before a merged function setting fails the release gate with the D2 line, that other resources keep `apply from main first (runbook)`, and that the way out is a new tag from a commit that holds the merge. The `restore-stage` sentence stays and names the D2 line.
- New paragraph "When CD stops at the CI check" in the same section. It covers all four messages; after "not found", "could not read" or "did not finish", wait until the CI run is green, then dispatch by hand. It also says: read the failing CI run, re-run the failed jobs, and dispatch again by hand only when the release exists (`gh release view <tag>`). If the `release` job did not succeed, re-running it creates the release and sends the dispatch itself. The dispatch command:

  ```text
  gh api repos/greeterhq/greeter-http/dispatches -f event_type=deploy-release -f 'client_payload[tag]=vX.Y.Z'
  ```

- "A release that needs another change": the sentence "Release mode passes only an update of the function" becomes "an update of the function's code".
- "Roll back prod", step 3: the root at the failed release's commit lacks every function setting that was merged and applied after that release, so the gate now refuses the roll-back. In that case, do steps 1 to 3 again with the root at the newest `main` commit whose `apply.yml` run applied to prod, in place of `<failed>`. Stage uses the same way out when `restore-stage` is refused.
- README.md: "`cd.yml` does not check CI itself" is now wrong, and the release gate passes only an update of the function's code. docs/observability.md: the same gate sentence.
- `cd.yml` comments: the flow summary names the CI check in `resolve`; the `resolve` comment no longer says the job only validates; the "Gate the plan (release mode)" comment says release mode passes the function's code update only; the `restore-stage` comment says a changed function setting makes its gate refuse. `ci.yml` comments: the `release` header and the dispatch step say CD waits for this whole run and that the dispatch stays the last step.

## Security considerations

Trust boundaries: the dispatch payload and the GitHub API answer are untrusted input to `resolve`; the Terraform plan JSON is untrusted input to the gate; the release's contents are untrusted input to `bin/package-lambda`. Findings, with the action taken:

1. **API values in bash tests.** A row field used in a numeric or ordering test (`id`, `created_at`) could make bash print `integer expression expected: <value>`, which puts payload text in the log and breaks the "no API text" rule, or abort in an unplanned way. Action: a row counts only when it has eight fields, `id` matches `^[1-9][0-9]{0,17}$` and `created_at` is an ISO 8601 UTC time; other rows are ignored and never printed. Scenario "A malformed API answer stops the release"; tasks 1.2, 1.8, 2.2.
2. **Default deny on the answer.** A bug that treats an empty or unknown conclusion as success would deploy a red release. Action: only status `completed` with the exact conclusion `success` passes; every other value, including `-`, `skipped`, `neutral`, `Success` and `success ` with a space, stops the run; an unexpected command failure aborts under `set -euo pipefail` before the outputs are written. Scenario "Only the conclusion success lets the release through"; tasks 1.2, 1.8, 2.2.
3. **Token scope of `resolve`.** `actions: read` also allows reading workflow logs and artifacts, and no narrower permission lists runs. Action: keep `resolve` to one step of repository-owned shell, with no `uses:` step, and `GH_TOKEN` only in that step's `env:`, so no third-party code ever holds the token. A structural example fails if a step or an `env` entry is added. Tasks 1.8, 2.2.
4. **A branch named like the tag.** `head_branch` holds a name, not a ref type, so a push run of a branch `vX.Y.Z` at the same commit would match. Only someone with push access can create it, and that person can already push tags and dispatch. The release assets that CD deploys come from the tag run's `release` job. Accepted, no code. Recorded so the reviewer can overrule it.
5. **Check and use are not atomic.** The run is read once; a later re-run of the run cannot undo a deploy, and CD can still be dispatched for an older tag whose CI succeeded (replay of a past release). Both exist today and need write access. Accepted, out of scope: the change narrows what a dispatch can deploy (a green CI run is required) and widens nothing.
6. **Log injection from plan attribute names.** The new function failure line prints attribute names from the plan JSON to stderr, which CD shows in the log. Action: every name goes through `TfPlanCheck.printable`, as the existing lines do, so a name with a newline and `::error::` becomes one line without a leading `::`. Tasks 1.9, 2.1.
7. **Job summary.** The summary holds stdout in a fenced block. A pass line can now name only `source_code_hash`, `filename` or the eleven computed names, matched exactly (a prefix such as `version_x` fails), so a plan cannot put Markdown there. Failure lines go to stderr, not the summary. No plan value is printed in either mode. Tasks 1.9, 2.1.
8. **New text in the plan and apply logs.** `Error: package-lambda: <message>` now passes the `Error:` filter of `plan.yml` and `apply.yml`. Every message holds only fixed text or the tag, which `PackageLambda::TAG` has already validated as `vX.Y.Z`; none holds a file name or text from the release's contents. A line that starts `Error:` cannot start a workflow command (those start `::`), and both workflows already cut lines to 300 characters, and `apply.yml` redacts ARNs and account numbers. Action: an example fails if a message holds anything else; the implementation adds no such message. Tasks 1.10, 2.4.
9. **No payload text in logs.** `gh` stderr is discarded, the four messages are fixed, and no field of any row is printed. Covered by the scenarios "An API failure that lasts stops the release" and "API text never reaches the log". No further action.
10. **Waiting holds the deploy lock.** `resolve` holds `cd-deploy` for up to 15 minutes, and anyone who can dispatch can queue runs. The job's `timeout-minutes: 20` bounds one run, and a hung `gh` fails closed because no output is written. Dispatching needs write access, as today. Accepted.
11. **Supply chain.** The change adds no action and no download; `gh` is the runner's. `bin/check-action-pins` (task 3.3) confirms no `uses:` line changed. No finding.
12. **Runbook command.** The dispatch command takes the operator's own `gh` login and a placeholder tag. The runbook must show no token. A docs example checks for token prefixes. Task 1.5.

## Risks / Trade-offs

- [The runs endpoint or its `path` value differs from what the check expects, so every release stops] → The check fails closed with the not-found message. Before merging, run one read-only `gh api` call for a past release tag and compare `path`, `event`, `head_branch` and `head_sha` (task 3.4).
- [A computed attribute the provider shows is missing from the 6.75.0 list, so a code release is refused] → The gate names it with `(known after apply)`. Compare against a real stage plan's `after_unknown` before the first release (task 3.4).
- [A re-run of failed jobs does not run `release` again, so CD is never dispatched] → The runbook gives the manual dispatch.
- [`resolve` waits while holding `cd-deploy`] → 15 minutes at most, and the usual wait is seconds because `release` is the last job of CI.
- [Release mode is stricter: a release with a stale root fails instead of reverting a setting] → Intended. The runbook gives the way out.

## Migration Plan

Merge the change, then cut the next release as usual. Nothing is deployed by the change itself. To roll back, revert the pull request; no state or secret is involved.

## Open Questions

None. Both were checked on 2026-12-22:

- The query of D1 for v0.5.35 at its commit returned one run: path `.github/workflows/ci.yml`, `head_branch` `v0.5.35`, `completed`, `success`. So `branch=<tag>` filters tag runs.
- A code-only plan with aws provider 6.75.0 (`publish` false) changes `filename` and `source_code_hash`, and only `last_modified` is unknown. It was made against a local state file, not the real stage.
