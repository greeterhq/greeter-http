## Context

greeter-http is a Rack app on Lambda. `GreeterHttp::App.build(greeting_counter:, clock:)` is the composition root and already accepts an injected counter, so a verification app needs no new production code. `pact ~> 2.1` (pact-ruby v2, FFI based, `http_pact_provider` DSL, config via `PACT_*` env vars) is already in the Gemfile test group. `spec/pact/pact_helper.rb` holds the rack-proxy rewind patch. Its `unless method_defined?(:rewind)` modifier on the `def` is intentional (define `rewind` only when missing), and the `reqind` typo has been fixed by the user.

CD (`cd.yml`) runs `resolve -> deploy-dev -> gate -> (restore-dev | deploy-prod)`, with the `prod` GitHub environment as the manual approval. `announce-stage` and `announce-prod` dispatch to greeter-acceptance. CI has no `workflow_dispatch` trigger today.

## Goals / Non-Goals

**Goals:** verify consumer pacts against the real app, gate CD with can-i-deploy, keep the broker's deployment record true, and never expose the broker's write token to pull request code.
**Non-goals:** see proposal.

## Decisions

1. **Verification spec.** `spec/pact/consumers/greeter_acceptance_spec.rb` requires `pact_helper`, builds `GreeterHttp::App.build(greeting_counter: counter)` with one `InMemoryGreetingCounter` held in a variable that provider state blocks mutate, and calls `http_pact_provider 'greeter-http', opts: {...}` tagged `:pact`. Provider states reset the counter first, then seed: "no greetings for ada" (empty), "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b" (one greeting for Ada under that key through the counter port), "any state" (no-op). No `GREETER_*` AWS env is read.
   Rejected alternative: `App.build_from_env` (reads env, could select DynamoDB). Explicit injection makes "no AWS" structural.
2. **Opts from env.** The gem reads `PACT_BROKER_BASE_URL`, `PACT_BROKER_TOKEN`, `PACT_PROVIDER_VERSION`, `PACT_PROVIDER_BRANCH` and `PACT_PUBLISH_VERIFICATION_RESULTS`. Selectors: `[{mainBranch: true}, {deployedOrReleased: true}, {matchingBranch: true}]`, `enable_pending: true`, `fail_if_no_pacts_found: true`. Local runs fall back to `git rev-parse HEAD`, the current branch and `publish: false`.
3. **Token split (the gem only reads `PACT_BROKER_TOKEN`).** The `contract` job maps the read-only secret onto that name: `PACT_BROKER_TOKEN: ${{ secrets.PACT_BROKER_READ_TOKEN }}` in the step `env:`. This is safe because the read token cannot publish, and the read/write secret of the same name exists only in the `pact-broker` environment, which a job without that environment cannot see.
4. **CI jobs.** Add `workflow_dispatch:` to `on:`. Both jobs have `needs: lint`, `if` excluding `repository_dispatch`, and `permissions: contents: read`.
   - `contract`: `if: github.event_name != 'repository_dispatch' && !(github.event_name == 'push' && github.ref == 'refs/heads/main')`. No `environment`. Read token, `PACT_PUBLISH_VERIFICATION_RESULTS: "false"`.
   - `contract-publish`: runs for a push to `main`, `environment: pact-broker`, `PACT_BROKER_TOKEN: ${{ secrets.PACT_BROKER_TOKEN }}` in `env:`, `PACT_PUBLISH_VERIFICATION_RESULTS: "true"`.
   - Common env: `PACT_BROKER_BASE_URL: ${{ vars.PACT_BROKER_BASE_URL }}`, `PACT_PROVIDER_VERSION: ${{ github.event.pull_request.head.sha || github.sha }}`, `PACT_PROVIDER_BRANCH: ${{ github.head_ref || github.ref_name }}`.
   A tag push is a push to a non-main ref, so it runs `contract` without publishing.
5. **CD gating as separate jobs.** The prod approval is requested when the `environment: prod` job queues, so can-i-deploy must be an earlier job. For consistency both are jobs:
   - `can-i-deploy-stage` (`needs: resolve`, `environment: pact-broker`); `deploy-dev` gets `needs: [resolve, can-i-deploy-stage]`.
   - `can-i-deploy-prod` (`needs: [resolve, gate]`, `environment: pact-broker`); `deploy-prod` gets `needs: [resolve, gate, can-i-deploy-prod]`.
   A failed or skipped need skips the dependent job, so no deploy step runs and no approval is requested. `restore-dev` runs only when `deploy-dev` succeeded, so a can-i-deploy failure triggers no restore.
6. **Recording jobs.** All declare `environment: pact-broker` and `permissions: {}`.
   - `record-stage`: `needs: [resolve, gate]`, version `needs.resolve.outputs.sha`, environment `stage`.
   - `record-prod`: `needs: [resolve, deploy-prod]` (smoke steps and rollback live in `deploy-prod`, so a failed smoke records nothing), environment `prod`.
   - `record-restore`: `needs: [restore-dev]`, `if: always() && needs.restore-dev.outputs.restored_sha != ''`, version `needs.restore-dev.outputs.restored_sha`, environment `stage`. It needs `always()` because `restore-dev` ends red by design.
7. **`restore-dev` output.** Add `outputs: restored_sha: ${{ steps.restored.outputs.sha }}`. A step `id: restored` runs after "Smoke dev (bin/smoke)" and before the final "Fail the run" step. It runs `gh api "repos/${GITHUB_REPOSITORY}/commits/${GOOD_TAG}" --jq .sha` with `GH_TOKEN: ${{ github.token }}` and `GOOD_TAG` from env, validates 40 hex characters (as `resolve` does) and writes `sha=` to `$GITHUB_OUTPUT`. Because it follows the smoke, a failed restore leaves the output empty and nothing is recorded.
8. **Running the CLI.** `docker run --rm -e PACT_BROKER_BASE_URL -e PACT_BROKER_TOKEN pactfoundation/pact-cli:<pinned> pact-broker ...`. Values come from the step's `env:`, are passed to docker by name only, and no `${{ secrets.* }}` appears in a `run:` script. The image tag is pinned; the exact tag and whether the entrypoint accepts `pact-broker <cmd>` are confirmed at apply time.
9. **Ordering relative to existing jobs.** `announce-stage` stays on `gate`; it and `record-stage` are independent.

## Security considerations

Reviewed against the repository security rules (least privilege, secrets by name, no interpolation into `run:`). Each finding says whether it needs code (a task in `tasks.md`) or is a configuration or accepted-risk note.

**S1. The `pact-broker` environment must not have required reviewers (config, plus a doc task).** Reviewers on that environment would pause every can-i-deploy and record job for approval, which breaks "no approval is requested". Protection comes from a deployment branch policy limited to `main` only. Task 5.1 documents this.

**S2. Workflow edits in a pull request cannot reach the write token (config, verified by a test).** A PR runs its own copy of `ci.yml`, so a malicious PR can add `environment: pact-broker`. The branch policy on `main` denies it, and `PACT_BROKER_TOKEN` is not a repository secret. Test 1.7 asserts the secret appears only under the allowed jobs, and the README states the branch policy is load-bearing.

**S3. The read token is exposed to PR code (accepted risk).** Same-repo PR code runs with `PACT_BROKER_READ_TOKEN` and could exfiltrate it. The token is read-only; it can read pacts and verification results but cannot publish, record deployments or change environments. It should be a broker token with read scope only and be rotatable. Fork PRs get no secret and fail, as accepted.

**S4. No `pull_request_target`, no checkout of untrusted refs with secrets (code, test).** Only `pull_request` is used. Test 1.7 asserts `pull_request_target` is absent from `ci.yml`.

**S5. Attacker-controlled context values stay out of scripts (code, test).** `github.head_ref` (branch name) is attacker-controlled. It is only used in `env:` (`PACT_PROVIDER_BRANCH`), never inside `run:`. Test 1.7 asserts no `${{ ... }}` expression appears in any pact-related `run:`, which covers both secrets and `github.head_ref`.

**S6. Tag input to `gh api` in `restore-dev` is validated (code).** `GOOD_TAG` comes from `bin/last-good-release`, which reads the ledger in another repository. The existing flow uses it in `gh release download` and the new step would use it in an API path. The step validates `^v[0-9]+\.[0-9]+\.[0-9]+$` before the call and the resulting sha as 40 hex characters. Task 4.5.

**S7. Pin the pact-cli image by digest (code).** A mutable tag lets a compromised or changed image receive `PACT_BROKER_TOKEN`. Pin `pactfoundation/pact-cli` by `@sha256:` digest. Task 4.7.

**S8. Token exposure within a job is minimised (code, test).** `PACT_BROKER_TOKEN` is set in the `env:` of the single docker step (or the single verification step) that needs it, not at job level, and passed to docker by name. Record and can-i-deploy jobs do not check out the repository, so no repository code runs next to the write token. `contract-publish` does check out and run repository code with the write token, but only for a push to `main`, after review. All checkouts in pact jobs use `persist-credentials: false`. Pact jobs never enable shell tracing (`set -x`). Tasks 3.2, 3.3, 4.7 and test 1.7.

**S9. Fail closed, never swallow broker errors (code, test).** No pact step uses `continue-on-error`, `|| true` or an `if: always()` that would let a failed can-i-deploy or record step be ignored. The only `always()` is on `record-restore`, which is guarded by a non-empty `restored_sha`. Test 1.8 asserts this.

**S10. Pacts are untrusted input to a local-only server (code, test).** Consumer pacts come from the broker and choose request paths, headers, bodies and provider state names. Verification replays them only against the in-process Rack app (in-memory counter, no outbound calls and no AWS). Unknown provider states fail rather than run anything. The pact-ruby v2 verifier starts a provider-setup server (default port 9001) and a proxy (default 9002). The spec binds them to loopback only, if the gem allows it. Otherwise this is recorded as an accepted CI-runner risk. Task 2.4 and test 1.9.

**S11. Broker URL must be HTTPS (code, test).** `PACT_BROKER_BASE_URL` is a repository variable and carries the bearer token on every request. The verification spec refuses a non-HTTPS URL unless it is a loopback address (local runs). The CD jobs check the same before invoking the CLI. Tasks 2.5, 4.7 and test 1.9.

**S12. Provider version cannot be spoofed by a PR into a trusted result (config).** Only `contract-publish` on `main` publishes, with the commit sha as version. The read token cannot publish, so a PR cannot create a "verified" result that can-i-deploy would accept.

**S13. Existing `Debug OIDC claims` step in `deploy-dev` (out of scope, noted).** It prints decoded OIDC claims (not the token), which is unrelated to this change. The new jobs do not copy it.

## Migration Plan

Already done by the repository owner (no `gh` commands are run by this change): the `pact-broker` environment restricted to `main`; secret `PACT_BROKER_TOKEN` in that environment; repository secret `PACT_BROKER_READ_TOKEN`; repository variable `PACT_BROKER_BASE_URL`; broker environments `stage` and `prod`.

Apply order: red tests and `pact_helper.rb` in one commit, then the verification spec, then `ci.yml`, then `cd.yml`. Rollback is a revert of the workflow changes; the broker keeps no state that blocks that.

## Risks / Trade-offs

- **can-i-deploy depends on a result for the tag's sha.** Results are published only from `contract-publish` on `main`, so a tag on a commit that never ran on `main` stays "unknown"; `--retry-while-unknown 6 --retry-interval 10` waits about a minute, then fails the deploy. Accepted.
- **Broker outage blocks deploys** (fail closed). Accepted.
- **Fork PRs** have no secrets and fail the `contract` job. Accepted by the user.
- **`pact-broker` environment is main-only.** CD runs on the default branch (repository_dispatch), so it can use it. A `workflow_dispatch` of `contract-publish` from another branch is not possible because that job only runs on a push to `main`.
- **Pending pacts** mean a new consumer pact does not fail the build until it has been verified once on `main`.
- **`record-restore` records only after a passing restore smoke**, so the broker's `stage` record can lag reality if the restore smoke fails. Accepted.
