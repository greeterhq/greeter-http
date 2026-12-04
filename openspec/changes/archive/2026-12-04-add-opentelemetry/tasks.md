# Tasks

Commit order: `test(add-opentelemetry): red` first, then `feat(add-opentelemetry): ...`.
Every example or scenario carries `@requirement-<slug>` and `@scenario-<slug>` tags
(slugs from the headings in `specs/request-telemetry/spec.md`). Do not edit
anything existing under `spec/` or `features/` to make a test pass, and do not
touch `tmp/` guard files. Do not add a `bundle install` task: the Gemfile edits are the owner's.

## 1. Red tests

- [x] 1.1 Write `spec/contracts/telemetry_contract.rb` (shared examples: `in_span` returns the block value, `span.set`, `span.record_error` sets ERROR and `error.type`, `count` default value 1, `record`, `invocation` yields once, returns the block value, flushes in `ensure` on return and on raise, still yields if its own setup fails) and `spec/adapters/in_memory_telemetry_spec.rb` including it. Verify it fails with `NameError` for `InMemoryTelemetry`.
- [x] 1.2 Write `spec/adapters/open_telemetry_telemetry_spec.rb`: includes the contract with an in-memory span exporter and a `StringIO`; asserts resource attributes, parent from `_X_AMZN_TRACE_ID` over the header, header fallback, an over-length value and a malformed value each ignored (one example each, for the variable and the header; an ignored variable falls back to the header), `force_flush` called with `FLUSH_TIMEOUT_MS`, hostile header injects no attribute and cannot change `service.name`, EMF lines (JSON, `_aws.CloudWatchMetrics`, namespace, both dimension sets, units), null SDK logger and JSON-only stdout, exactly one export-failure log line per invocation with no header, credential, URL or request body text, exceptions swallowed. Verify red for `NameError`.
- [x] 1.3 Write `spec/adapters/rack_app_telemetry_spec.rb` with `InMemoryTelemetry`: span outcome, `greeter_core_version` and `name_hash` for created, replayed, invalid_name (no counter write), unavailable (`record_error`, `503`, `Retry-After`); `Requests` and `Duration` per status and `Synthetic`; no raw name and no Idempotency-Key value in any span, metric or log line; `error.type` carries no message; a raising adapter leaves the response unchanged. Verify red.
- [x] 1.4 Write `spec/adapters/lambda_handler_telemetry_spec.rb`: the handler calls `telemetry.invocation(carrier:)` with the event headers around the app call, for `201`, `503` and an app that raises (exception propagates). Verify red.
- [x] 1.5 Write `spec/composition/telemetry_composition_spec.rb` (public readers only, no `instance_variable_get`): `App.build` defaults to `InMemoryTelemetry`; `build_handler` wires one `OpenTelemetryTelemetry` into the handler and the Rack app. Write `spec/architecture_telemetry_spec.rb`: only `app.rb` names the concrete telemetry adapters, nothing under `lib/greeter_http/application/` calls `invocation`, only `lambda_handler.rb` does. The new spec also asserts that `RackApp` and `LambdaHandler` default to `InMemoryTelemetry` (in a file `spec/adapters/telemetry_defaults_spec.rb`). `spec/architecture_spec.rb` skips every file under `lib/greeter_http/adapters/`, so the defaults in `rack_app.rb` and `lambda_handler.rb` are allowed. It must still pass. Verify the new ones are red.
- [x] 1.5a Append `InMemoryTelemetry` and `OpenTelemetryTelemetry` to `CONCRETE_ADAPTERS` in `spec/architecture_spec.rb` so the "only app.rb references concrete adapters" check covers them outside `lib/greeter_http/adapters/`. This is an edit to an existing spec file, authorised by the owner for this one change and nothing else in that file. Verify it passes on the current tree (the names do not exist yet) and fails if either name is referenced from `lib/greeter_http/application/` or `lib/greeter_http/ports/`.
- [x] 1.6 Write `spec/infra/template_telemetry_spec.rb`: layer ARN, three env vars, exactly one new inline statement (three actions, Resource `*`, no Condition), no managed policy ARN, DynamoDB and KMS statements unchanged; `collector.yaml` receiver is `localhost:4318` with no `0.0.0.0`, `traces_endpoint` is the plain https URL, authenticator `sigv4auth`. Verify red.
- [x] 1.7 Write `spec/bin/iam_check_spec.rb`: `bin/iam-check` exits 0 on the updated template, and exits 1 and names the statement for (a) any other statement with `Resource: '*'` and (b) the X-Ray statement with a fourth action. Verify red.
- [x] 1.8 Write `spec/bin/cold_start_gate_spec.rb` with fixture reports in `spec/fixtures/cold_start/` (`before-dev.txt` is a copy of the real 7-day baseline: 91 cold starts, mean 670.1 ms; `after-within.txt` mean 720.1 ms and 60 cold starts; `after-above.txt` mean 720.2 ms and 60 cold starts; `after-too-few.txt` mean 650.0 ms and 49 cold starts): `bin/cold-start-gate BEFORE AFTER` prints `PASS` and exits 0, prints `STOP` with both means and exits 1, prints `INSUFFICIENT` and exits 2. Verify red (script missing).
- [x] 1.9 Update the expectation in `spec/bin/guard_test_edits_spec.rb` ("runs the guard script on PreToolUse") to build the hook command from `.ruby-version`: `source "$HOME/.rvm/environments/ruby-<version>" && bin/guard-test-edits`. This is an owner-authorised edit; commit 54ac9d5 added the prefix. Do not change `.kiro/hooks`. Verify the example passes.
- [x] 1.10 Commit as `test(add-opentelemetry): red` with the red output in the commit body.

## 2. Port and in-memory adapter

- [x] 2.1 Add `lib/greeter_http/ports/telemetry.rb` (abstract, `NotImplementedError`, documents `invocation` as LambdaHandler-only and `record_error`). Verify the task 1.1 specs load it.
- [x] 2.2 Add `lib/greeter_http/adapters/in_memory_telemetry.rb` recording spans, metrics and invocations (carrier, flush count). Verify task 1.1 specs pass.

## 3. OpenTelemetry adapter

- [x] 3.1 Add `lib/greeter_http/adapters/open_telemetry_telemetry.rb`: provider, resource, OTLP/HTTP exporter, X-Ray propagator, `in_span`, `record_error`, `invocation` with parent extraction and flush, null SDK logger, sanitised once-per-invocation error handler, rescue of `StandardError` everywhere. Verify the span, invocation and failure examples of task 1.2 pass.
- [x] 3.2 Add EMF output to the same adapter (`count`, `record`, units table, injected `io:` and clock). Verify the EMF examples of task 1.2 pass.
- [x] 3.3 Verify `bundle exec rspec spec/architecture_spec.rb spec/architecture_telemetry_spec.rb` passes (OTel gems required only from the adapter file and `app.rb`).

## 4. Instrument and compose

- [x] 4.1 Add `telemetry:` (default `InMemoryTelemetry.new`, no nil checks) and a public `telemetry` reader to `RackApp`, and a public `app` reader to `VersionHeaders`: `greeting.create` span, `outcome`, `greeter_core_version`, `name_hash`, `synthetic`, `record_error`; `Requests` and `Duration` with `Outcome` and `Synthetic`. Verify task 1.3 passes and `spec/adapters/rack_app_logging_spec.rb` is unchanged and green.
- [x] 4.2 Add `telemetry:` (default `InMemoryTelemetry.new`, no nil checks) and a public `telemetry` reader to `LambdaHandler` and run each call inside `invocation(carrier: event headers)`. Verify task 1.4 passes and `spec/adapters/lambda_handler_spec.rb` is unchanged and green.
- [x] 4.3 Wire telemetry in `lib/greeter_http/app.rb` only. Verify tasks 1.5 pass and `bundle exec rspec` is green.

## 5. Infrastructure

- [x] 5.1 Add `collector.yaml` at the repo root exactly as in `design.md`. Verify the collector examples of task 1.6.
- [x] 5.2 Edit `infra/template.yaml`: layer, three env vars and the one X-Ray inline statement (three actions, Resource `*`, no Condition, no managed policy). Verify task 1.6 passes.
- [x] 5.3 Extend `bin/iam-check` with exactly one exception: a statement whose actions are exactly those three X-Ray actions with Resource `*`. Every other `*` Resource and the same statement with an extra action must still fail. Verify task 1.7 passes and `bin/iam-check` exits 0.
- [x] 5.4 Run `bin/security-scan`. If checkov flags only the X-Ray `*` statement, add a `Metadata.checkov.skip` on `GreeterFunction` with the design's rationale. Verify cfn-lint and checkov are clean. Any other finding: stop and report.
- [x] 5.5 Write `bin/cold-start-gate BEFORE AFTER` (executable Ruby, standard library only). It reads the `cold starts` and `init mean` lines of two `perf/cloudwatch_init_duration.rb` reports. If either report has fewer than 50 cold starts it prints `INSUFFICIENT` and exits 2. Otherwise it prints `PASS` and exits 0 when after-mean <= before-mean + 50 ms (compared at 0.1 ms precision, so 670.1 and 720.1 pass), or prints `STOP` with both means and exits 1. Verify the task 1.8 specs pass and the script is `rubocop` clean.

## 6. Docs and ADR

- [x] 6.1 Write `docs/adr/0003-telemetry-port-and-backends.md` (Status, Context, Decision, Consequences) covering OTel for traces, EMF for SLO metrics, the accepted `*` finding (with the reason no `aws:ResourceAccount` condition is used), the accepted header-forced-sampling finding and the cold-start gate. Verify `bundle exec rspec spec/docs/adr_spec.rb` passes.
- [x] 6.2 Update `docs/observability.md` with the span, metric names, dimensions and the EMF namespace. Verify names match `specs/request-telemetry/spec.md`.

## 7. Verify and docs

- [x] 7.1 Run `bundle exec rspec` and `bundle exec cucumber`; verify both are green.
- [x] 7.2 Run `bundle exec rubocop`; verify no offenses.
- [x] 7.3 Run `sam validate --lint`, `bin/iam-check` and `bin/security-scan`; verify clean. If `sam validate` needs AWS credentials, stop and report.
- [x] 7.4 Run `openspec validate add-opentelemetry --strict`; verify it passes.

## Workflow follow-up

- After the release reaches dev, confirm spans appear in X-Ray. If not, stop and ask the owner.
- Manual, by the owner, no earlier than 2026-12-08T12:31Z: run `STACK=greeter-http-dev WINDOW_MINUTES=<minutes since Deploy dev finished (2026-12-04T12:30:56Z)> bundle exec ruby perf/cloudwatch_init_duration.rb > tmp/cold-start-after-dev.txt` so that only cold starts after the deploy are counted (if `bin/cold-start-gate` exits 2, run it again a day later), then `bin/cold-start-gate tmp/cold-start-before-dev.txt tmp/cold-start-after-dev.txt`, and record the result (PASS, STOP or INSUFFICIENT, with both means and cold-start counts) in the After row of `design.md` and in `docs/adr/0003-telemetry-port-and-backends.md`. On STOP the release does not go beyond dev until the owner decides: accept it and record why in the ADR, or change the design. On INSUFFICIENT, repeat once more cold starts have occurred. Do not run the script or `bin/cold-start-gate` against AWS from the change.
- Do not edit `perf/cloudwatch_init_duration.rb`; it defaults to a `sam-app` stack that no longer exists.
