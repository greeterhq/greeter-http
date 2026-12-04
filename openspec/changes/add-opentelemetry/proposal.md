# Proposal

## Why

greeter-http has one structured stderr log line per request and X-Ray active
tracing at the Lambda level, but no application spans and no SLO metrics. Wave 1
needs per-request outcome and duration metrics (with synthetic traffic split
out) and a span per greeting that joins the API Gateway / X-Ray trace, without
leaking guest names and without changing the HTTP contract.

## What Changes

- Add an outbound `Telemetry` port (`lib/greeter_http/ports/telemetry.rb`):
  `in_span` (the span handle has `set` and `record_error`), `count`, `record`,
  and `invocation(carrier:)`, which only `LambdaHandler` calls.
- Add two adapters: `InMemoryTelemetry` (tests) and `OpenTelemetryTelemetry`
  (Lambda). The latter sends spans through the OpenTelemetry Ruby SDK and OTLP/HTTP
  to the ADOT collector layer on `http://localhost:4318`, and writes metrics as
  CloudWatch EMF JSON lines on stdout.
- Instrument `RackApp` with a `greeting.create` span and the `Requests` and
  `Duration` metrics. `LambdaHandler` runs each call inside `invocation`, which
  takes the trace parent from `_X_AMZN_TRACE_ID` (falling back to the
  `X-Amzn-Trace-Id` header) and force-flushes the tracer provider in an `ensure`.
- Wire the adapters only in `lib/greeter_http/app.rb`.
- SAM: add the ADOT collector layer, three environment variables, one inline
  X-Ray write statement (`xray:PutTraceSegments`, `xray:PutSpans`,
  `xray:PutSpansForIndexing` on `*`, with no Condition), and a
  `collector.yaml` at the repo root. The `*` Resource is an accepted finding:
  these actions support no resource types. `bin/iam-check` gets one exact exception.
- Add ADR `docs/adr/0003-telemetry-port-and-backends.md`.
- Gate the release on the mean Init Duration of `greeter-http-dev` over 7 days
  (baseline 670.1 ms, gate 720.1 ms, at least 50 cold starts) with a new script,
  `bin/cold-start-gate`. Above the gate the release stops for the owner's decision. Baseline and after figures live in `design.md`.
- No **BREAKING** changes. Status codes, headers and bodies are unchanged.

## Capabilities

### New Capabilities
- `request-telemetry`: spans, metrics and failure behaviour of the telemetry
  emitted per request, including the no-raw-name guarantee, the function role's
  X-Ray statement, the localhost-only collector and the cold-start gate.

### Modified Capabilities
<!-- None. The HTTP behaviour in greeting-counter and synthetic-traffic is unchanged. -->

## Non-goals

- No change to the HTTP contract, `openapi.yaml`, or Pact interactions.
- No dashboards, alarms or SLO definitions (the metrics are the input to them later).
- No change to the existing stderr JSON log line, other than reusing its `name_hash`.
- No tracing inside the DynamoDB adapter or `Greeter::Core`, and no
  auto-instrumentation gems.
- No metrics through the OTel metrics SDK or the collector; EMF only.
- No Wave 2 deployment tooling changes, no CD workflow change for the cold-start
  gate, and no edits to `perf/cloudwatch_init_duration.rb`.

## Impact

- Repos: greeter-http only. **greeter-core is not affected** (not reopened,
  subclassed or vendored).
- Code: `lib/greeter_http/ports/telemetry.rb`, two new adapters, `rack_app.rb`,
  `lambda_handler.rb`, `app.rb`, and `bin/iam-check` (one exact exception, with a new spec).
- Infra: `infra/template.yaml` and new `collector.yaml`. `infra/cd-deploy-policy.json`
  needs no change (the owner checked it, see design.md). `bin/security-scan`
  (checkov, cfn-lint) must stay clean.
- Dependencies: `opentelemetry-sdk`, `opentelemetry-exporter-otlp`,
  `opentelemetry-propagator-xray` (already in `Gemfile` and `Gemfile.lock`, owned by the owner).
- Docs: ADR 0003, `docs/observability.md`.
- Risk: the mean Init Duration must stay within 50 ms of the baseline, or the owner decides.
