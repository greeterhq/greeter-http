# Design

## Context

See proposal.md for motivation. Current state, from reading the repo:

- `ci.yml` `functional` job ("Functional Test") has one `actions/checkout` step, no `timeout-minutes`, and no `persist-credentials`.
- Local Pact verification builds its options in `spec/support/greeter_pact.rb` (`provider_opts`). It calls `free_port` three times; each call binds `TCPServer.new('127.0.0.1', 0)`, reads the port and closes it. Two calls can return the same port, and the port can be taken by another process before the verifier binds it. The local specs call `GreeterPact.local_config(...).new_verifier.verify!`.
- Because the port code lives under `spec/`, requirement 3 is a `spec/` edit, not a `lib/` edit.
- `bin/security-scan` runs `bundle exec bundle-audit update || printf '  WARN: advisory DB update failed; scanning with the existing DB.\n'` and ignores `STRICT` for that step. `failures` is the counter that drives the exit code.
- `App.build_handler` defaults `telemetry:` to `OpenTelemetryTelemetry.new`, which exports to `localhost:4318` and logs `telemetry export failed` when nothing listens.
- `FIXTURES` is defined inside `RSpec.describe` blocks in two spec files, which makes it a top-level constant, so the second definition warns "already initialized constant".

## Goals / Non-Goals

**Goals:**
- Each of the six items is verified by a test that is red first, for the right reason.
- A full `bundle exec rspec` run is quiet: no "telemetry export failed", no "already initialized constant".

**Non-Goals:**
- No change under `lib/`, `infra/` or to `cd.yml`; no version bump.
- No new Pact helper gem and no change to how the broker path picks ports beyond sharing the same port picking and retry.

## Decisions

1. **Capabilities.** Requirements 1 and 2 go to `live-docs-traceability` (it already specifies the `functional` job), 3 to `pact-provider-verification`, 4 to `dependency-scanning`. All are ADDED, not MODIFIED, because no existing requirement text changes. Items 5 and 6 are hygiene and carry no requirement.

2. **Retry means 3 attempts in total** ("up to 3 times"). Assumption; if 3 retries after the first attempt were meant, change the spec scenario "Startup gives up after three attempts" and the constant together. Only `Errno::EADDRINUSE` is retried, so a real failure surfaces on the first attempt.

3. **Ports.** Pick three ports in one pass, rejecting duplicates, then retry the whole set on `EADDRINUSE`. Alternative: keep three independent `free_port` calls and only add retry. Rejected, because duplicate ports would pass a retry only by luck. The port picker and the attempt limit are injectable keyword arguments so the specs can force a duplicate and a collision without opening real sockets. The retry wraps verifier startup in `spec/support/greeter_pact.rb`; the local verification specs keep calling the same entry point.

4. **Where requirement 3 is tested.** New examples in `spec/tooling/greeter_pact_ports_spec.rb`. Not under `spec/pact/`: that directory is tagged `pact: true` and excluded from a plain run, and every file in `spec/pact/consumers/` must be named in the CI local pact step, which would force a `ci.yml` step change.

5. **security-scan.** On a failed `bundle-audit update`: under `STRICT=1` print `  FAIL: advisory DB update failed` and increment `failures`; otherwise print `  WARN: advisory DB update failed; results may be stale`. `bundle-audit check` runs in both cases, so a stale database does not hide a vulnerable gem. The spec's test stubs `bundle`, `cfn-lint` and `checkov` on `PATH`, because under `STRICT=1` a missing scanner also fails the run and would hide the cause.

6. **Telemetry in specs.** `openapi_contract_spec.rb` and `http_security_spec.rb` pass `telemetry: GreeterHttp::Adapters::InMemoryTelemetry.new`. In `telemetry_composition_spec.rb` the example keeps calling `build_handler` with no `telemetry:`, so it still tests the default wiring, and stubs creation of the OTLP exporter so it returns an in-memory span exporter. Confirmed in the security review: `OpenTelemetryTelemetry#build_exporter` calls `OpenTelemetry::Exporter::OTLP::Exporter.new(endpoint: ...)`, so that is the constructor to stub. Fallback: pass `OpenTelemetryTelemetry.new(span_exporter: <in-memory exporter>)`, which still uses the real adapter. The example's scenario tag is unchanged.

7. **FIXTURES.** Replace the constant with a helper method (`def fixtures_dir`) in each file. Both files define `load_event` already, so the change is local.

8. **Order and the test guard.** `spec/` and `features/` are read-only for the agent until the user creates `tmp/allow-test-edits` in their own terminal. Groups 1 and 2 are the `spec/` edits and run while that gate is open. Group 3 edits `ci.yml` and `bin/security-scan`, which are not guarded. The user closes the gate after group 2. The agent never creates, deletes or names that file.

## Security considerations

- **Credential exposure (#65).** `persist-credentials: false` stops `actions/checkout` from writing the job token into `.git/config`, where later steps (including `bundle exec` and any gem code) could read it. The `functional` job needs no push access, and top-level `permissions` stays `contents: read`.
- **Bounded job time (#72).** `timeout-minutes: 15` limits how long a hung step holds a runner with the job token. Cleanup does not depend on the "Stop DynamoDB Local" step (`if: always()`): `ubuntu-latest` is an ephemeral hosted runner, so the container and token go away with the VM. The timeout is set on the job, not on steps, so it covers every step in `functional`.
- **Loopback only.** The retry must not widen where the verifier listens. Ports are probed and bound on `127.0.0.1`, as the existing "Pact verification uses only safe endpoints" requirement demands.
- **Fail closed on stale advisories.** Under `STRICT=1`, which CI sets, a failed advisory database update is now a failure instead of a warning, so the "Security Test" job cannot pass on an old database. The non-strict path stays soft for laptops and says the results may be stale. Neither message prints environment values, URLs or tokens.
- **No bypass or ignore.** The change adds no `--ignore`, no `continue-on-error` and no `|| true` to the Security Test path. The old `|| printf` that swallowed the failure is replaced by an explicit branch.
- **Guard and secret hygiene.** The agent does not create or name `tmp/allow-test-edits`, does not edit `.talismanrc` and does not commit. No new secret, token or workflow permission is introduced, and no `${{ }}` expression is added to any `run:` script.

### Security review findings

Reviewed against the proposal, the delta specs, tasks.md and the files they touch. Findings S1 to S5 need code and are tasks. S6 to S8 are checked and need no change.

- **S1 (low, fixed in this document).** The first draft said the `if: always()` cleanup step covers a job timeout. Cleanup does not depend on it (see "Bounded job time"). No code.
- **S2 (medium, task 2.4).** `build_handler` with no `telemetry:` builds the real adapter, which reads `OTEL_EXPORTER_OTLP_ENDPOINT` from `ENV` and falls back to `http://localhost:4318`. A developer or CI environment that sets that variable to a real collector would receive test spans from the composition spec if the exporter stub did nothing. The example must fail if the stubbed constructor was not the one used, and must not rely on the environment variable being unset.
- **S3 (medium, task 1.2).** The `security-scan` examples run a script that reads `STRICT` from the environment and calls `bundle`, `cfn-lint` and `checkov`. An inherited `STRICT=1` would break the non-strict example, and an unstubbed tool could reach the network or the real advisory database. Each example must set `STRICT` explicitly (unset for the non-strict case), put the stubs first on `PATH`, and assert that the stubbed `bundle-audit update` was called, so it cannot pass because the script exited early.
- **S4 (low, task 1.1).** A workflow example that finds no job named "Functional Test", or no checkout step, would pass vacuously on a `.each` over an empty list. Both examples must fail when the job is missing, and the checkout example must require at least one checkout (as the spec scenario says).
- **S5 (low, tasks 2.1 and 2.2).** The retry shares `provider_opts` with `broker_opts`, whose run holds the broker token and has a rule against logging wire output. A retry log line must be a fixed text with the attempt number only: no exception message, URL or environment value. The port picker must bind `127.0.0.1` only, and the examples assert it. The retry is limited to local verification, as the requirement says; the broker run keeps one attempt, and a port race there stays an explicit failure.
- **S6 (checked, no change).** `ci.yml` sets `STRICT: "1"` on the "Security Test" step, so the fail-closed branch applies in CI. The non-strict WARN stays soft for laptops by design.
- **S7 (checked, no change).** Nothing in `functional` needs the persisted token: the only `git` calls in the specs are local reads (`rev-parse` in `spec/support/greeter_pact.rb`), and the artifact uploads read `coverage/` and `tmp/repo-trace.json`, never `.git`.
- **S8 (checked, no change).** The change adds no action, gem, secret, permission or `${{ }}` expression. The existing SHA pin and version comment on the checkout step stay, so the pin check is unaffected.

## Risks / Trade-offs

- [A free port is taken between probing and binding] → The retry limit of 3 covers it; the residual failure is explicit (`Errno::EADDRINUSE`), not a hang.
- [`timeout-minutes: 15` is too short for a slow runner] → Recent Functional Test runs should be checked for duration before merge; raise the value in a follow-up change if needed. The value is fixed by this change's requirement.
- [Stubbing the OTLP exporter constructor ties the composition spec to adapter internals] → Fall back to injecting a span exporter into the real adapter (decision 6).
- [A new STRICT failure makes the Security Test job fail on a transient network error] → Intended: the job has no bypass. Re-run the job.
- [Existing specs may assert the old WARN text "scanning with the existing DB"] → Search `spec/` for it in task 1.3; if a guarded spec asserts it, stop and report instead of editing it to pass.
