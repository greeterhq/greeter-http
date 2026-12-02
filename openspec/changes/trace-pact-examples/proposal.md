# Proposal

## Why

pact 2.1.2 tags every example under `spec/pact/` with `pact: true` and excludes it from a plain `rspec` run. The `functional` job's repo trace therefore has no results for `verify-consumer-pacts-against-the-real-rack-app`, `detect-breaking-changes-to-the-response-body`, `verification-touches-no-aws-service`, `pact-verification-uses-only-safe-endpoints` and `broker-verification-logs-no-http-wire-output`. The coverage gate in greeter-docs fails on `main` because of it.

## What Changes

- Add a step to the `functional` job in `.github/workflows/ci.yml`, after the RSpec step and before "Merge repo traces". It runs `bundle exec rspec -t pact` on the three local pact files (`local_verification_spec.rb`, `safe_endpoints_spec.rb`, `broker_logging_spec.rb`) with `REPO_TRACE_PATH=tmp/repo-trace-pact.json` and `--format progress --format RepoTraceFormatter`.
- The step has no `PACT_*` env and no secrets, never runs `greeter_acceptance_spec.rb` (the broker spec), and fails the job on any failure.
- Add `tmp/repo-trace-pact.json` to the inputs of "Merge repo traces".
- `bin/merge-repo-trace` takes exactly two inputs today, so it must accept two or more inputs. It still validates every input in full, requires the shared fields to agree, and rejects a duplicated result across any pair.
- Add a spec check that every file in `spec/pact/consumers/` except `greeter_acceptance_spec.rb` is listed in the step, so a new local pact file cannot be left out silently.
- The `contract` and `contract-publish` jobs are not touched.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `live-docs-traceability`: MODIFIED "CI publishes the trace on main and weekly" (the `functional` job also records and merges a local-pact trace; three new scenarios). MODIFIED "The RSpec and Cucumber traces merge into one trace" (the merge accepts more than two inputs; one new scenario).

## Non-goals

- No change to the `contract` or `contract-publish` jobs, the Pact Broker settings, or `greeter_acceptance_spec.rb`.
- No change to the trace schema (`greeterhq.repo-trace.v1`) or to `RepoTraceFormatter`.
- No change to how pact examples are tagged, and no workaround for pact's `pact: true` tagging in `spec_helper` or `.rspec`.
- No change to the upload, `notify-docs` or release logic, or to greeter-docs.

## Impact

- Repos: greeter-http only. greeter-core is not affected.
- Files: `.github/workflows/ci.yml`, `bin/merge-repo-trace`, new tests in `spec/workflows/` and `spec/bin/`.
- Behavior: the merged `repo-trace` artifact gains results from the local pact examples, which clears the greeter-docs coverage failure on the next `main` run.
