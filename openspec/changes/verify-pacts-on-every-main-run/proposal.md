## Why

Only a push to `main` publishes provider verification results, from the `contract-publish` job. When greeter-acceptance publishes a new pact, nothing verifies it on `main` until the next push, so `can-i-deploy` has no result for the new consumer version. A maintainer cannot fix that by hand: a `workflow_dispatch` on `main` runs the read-only `contract` job, which never publishes.

Failures on pending pacts are also hidden. Pending failures do not fail the job, so run 46309071802 published `success=false` to the broker while the Contract Test (publish) job was green. Nobody sees the failure unless they read the log.

## What Changes

- `ci.yml`: `contract-publish` runs when `github.ref` is `refs/heads/main` and the event is `push`, `schedule` or `workflow_dispatch`. `contract` runs for every other event, and still never for `repository_dispatch`.
- The weekly scheduled run (`17 6 * * 1`) now verifies and publishes. A `workflow_dispatch` on `main` verifies a newly published consumer pact straight away.
- New `bin/pact-pending-warnings`: a filter that passes the verifier output through unchanged, strips ANSI colour codes from its own copy, and prints one `::warning::` annotation per pending failure, naming the provider state and the interaction description. It always exits 0.
- In both contract jobs, the verification step runs with `set -o pipefail` and pipes the verifier output into `bin/pact-pending-warnings`. The step's exit code stays the verifier's.
- No change to `environment: pact-broker`, the token-scope rules or the `PACT_PUBLISH_VERIFICATION_RESULTS` values of either job.
- `spec/workflows/pact_ci_spec.rb`: the examples `contract-job-triggers` and `main-push-triggers-the-publishing-job` are rewritten to the modified scenarios, with the maintainer's approval. New examples cover the scheduled run, a dispatch on `main` and the pending warning.

## Capabilities

### New Capabilities
None.

### Modified Capabilities
- `pact-provider-verification`: the archived requirement from add-pact-provider-verification is modified. "Contract jobs in CI" gets the new triggers, and its verification step now pipes into `bin/pact-pending-warnings`. A new requirement, "Pending pact failures are reported as warnings", is ADDED and describes the script. "Pact sources and result publishing" and "Unprivileged verification uses a read-only token" are reworded to match the new triggers; their scenarios keep the same meaning.

## Impact

- Repos touched: greeter-http only. greeter-core is not affected and must not be changed.
- Files: `.github/workflows/ci.yml`, `spec/support/greeter_pact.rb` (SC8), `spec/pact/consumers/broker_logging_spec.rb` (new), `bin/pact-pending-warnings` (new), `spec/bin/pact_pending_warnings_spec.rb` (new), `spec/workflows/pact_ci_spec.rb`, fixtures under `spec/fixtures/pact-verifier-output/` (new), and the README if it describes when the contract jobs run.
- The weekly run and manual dispatches on `main` now use the `pact-broker` environment and its read/write token, and publish results for the `main` commit sha. A dispatch and a push for the same sha can both publish, and the broker records both.

## Non-goals

- No change to `cd.yml`, `can-i-deploy` or the record jobs.
- No change to greeter-core, `vendor/greeter-core-api.md`, `lib/` or the HTTP contract.
- No change to the cron schedule (`17 6 * * 1` stays weekly).
- No change to the consumer version selectors or the pending or WIP settings. `spec/support/greeter_pact.rb` changes only to quiet the broker verification logging (design SC8).
- Pending failures do not fail the job.
- No Pact Broker webhook that triggers CI when a consumer publishes.
