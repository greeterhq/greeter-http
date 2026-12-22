# 3. Telemetry port and backends: OpenTelemetry for traces, EMF for SLO metrics

## Status

Accepted (2026-12-03)

## Context

The service wrote one structured log line per request and relied on Lambda's
active X-Ray tracing for the function segment. It had no spans for the greeting
itself and no per-request metrics to hang SLOs on, such as request count and
duration by outcome with synthetic monitoring traffic kept apart.

Two signals have different needs. Traces need a parent from the incoming
`X-Amzn-Trace-Id` trace and a way out of the function that survives Lambda
freezing between calls. Metrics for SLOs need to be cheap, dimensioned by
`Synthetic` and `Outcome`, and available even when no collector is running.

## Decision

Telemetry is an outbound port, `Ports::Telemetry`, with `in_span`, `count`,
`record` and `invocation(carrier:)`. Application code and the Rack app depend on
the port. Two adapters implement it: `InMemoryTelemetry` for tests and local
runs, and `OpenTelemetryTelemetry` on Lambda. Only `app.rb` chooses the Lambda
adapter.

- **Traces use OpenTelemetry.** The OpenTelemetry Ruby SDK sends spans over
  OTLP/HTTP to the ADOT collector layer on `localhost:4318`, which signs and
  forwards them to X-Ray. The X-Ray propagator makes the `greeting.create` span a
  child of the Lambda trace. `invocation` takes the parent from
  `_X_AMZN_TRACE_ID` (falling back to the `X-Amzn-Trace-Id` header) and
  force-flushes the tracer provider before the handler returns, because Lambda
  freezes the sandbox between invocations. The flush waits at most one second.
- **SLO metrics use CloudWatch EMF.** `Requests` and `Duration` are written as
  one JSON line each on stdout, in the namespace `greeterHQ/greeter-http`, with
  the dimension sets `[Service, Synthetic]` and `[Service, Synthetic, Outcome]`.
  EMF needs no API call, adds no work to the invocation beyond a write, and works
  while the collector is frozen or down.
- **No raw guest name or idempotency key** appears in any span, metric or log
  line. Spans carry the existing SHA-256 `name_hash`.
- **Telemetry never fails a request.** Every adapter call rescues errors, the
  caller's block always runs, and an export failure is logged once per
  invocation as an error class and a fixed message only.

### Accepted finding: `Resource: '*'` on the X-Ray statement

The function role gains one inline statement: `xray:PutTraceSegments`,
`xray:PutSpans` and `xray:PutSpansForIndexing` on Resource `*`. The repository
rule is no `*` in Action or Resource, and `bin/iam-check` enforces it. These
three actions support no resource types, so `*` is the narrowest Resource
possible. The statement has no condition. An `aws:ResourceAccount` condition was
considered and dropped: the actions always write to the caller's own account, so
the condition restricts nothing, and if the key were absent from the request
context it would silently deny trace writes. `bin/iam-check` allows exactly this
statement (the three actions on `*`) and still rejects every other `*` Resource
and the same statement with an extra action.

### Accepted finding: header-forced sampling

With `_X_AMZN_TRACE_ID` unset, a client could send `X-Amzn-Trace-Id` with
`Sampled=1` and force a span to be sampled, which raises trace volume. The
impact is low. The Lambda-provided variable takes priority over the header, and
values over 1,024 characters or not a valid trace header are ignored. The header
sets only the trace id, parent id and sampled flag, never an attribute or the
service name.

### Cold-start gate

The ADOT collector runs as a Lambda extension, so its start-up counts toward Init
Duration. The release is gated by `bin/cold-start-gate BEFORE AFTER`, which
compares the mean Init Duration of two `perf/cloudwatch_init_duration.rb` reports
for `greeter-http-dev` over 7 days. It prints `PASS` when the after-mean is no
more than 50 ms above the baseline (670.1 ms, so at most 720.1 ms), `STOP` with
both means when it is higher, and `INSUFFICIENT` when either report has fewer
than 50 cold starts. On `STOP` the release waits for the owner, who either
accepts the regression, recording the reason in this ADR, or changes the design.
The After measurement counts only cold starts after the deploy: `WINDOW_MINUTES`
is the number of minutes since Deploy dev finished (2026-12-04T12:30:56Z), and
the script is run no earlier than 2026-12-08T12:31Z. If `bin/cold-start-gate`
exits 2, it is run again a day later. Status: measured 2026-12-08, STOP, accepted by the owner (see the accepted finding below).
The measured result is recorded in the After row of the change's `design.md`.

### Accepted finding: cold-start regression

Measured on 2026-12-08 over the 5,770 minutes after Deploy dev (2026-12-04T12:30:56Z): 136 cold starts, Init Duration min / max 794.0 / 1806.0 ms, mean 1097.2 ms, p95 1242.0 ms. `bin/cold-start-gate` printed `STOP`: the mean is 427.1 ms above the 670.1 ms baseline, and the limit is 720.1 ms. The owner accepts the regression. In the same window, `HttpLatencyP95Alarm` on `greeter-http-dev` was in ALARM only once, for one minute (2026-12-05T12:22:49Z to 12:23:49Z). That was during the deliberate v0.5.27 k6-latency failing-path release. Every other dev alarm went only from INSUFFICIENT_DATA to OK. Follow-up (Phase 9): 512 MB was measured against 256 MB (see "Measured: memory 512 MB against 256 MB (#73)" below). The fallback designs in the add-opentelemetry design remain open: build the tracer provider lazily, require the OTel gems lazily, trim the collector config.

### Measured: memory 512 MB against 256 MB (#73)

The rule was set before measuring (change `measure-memory-size`, design.md D5): keep
512 MB in stage only if the mean Init Duration falls by 200 ms or more, over at
least 50 cold starts at each size, and the added compute cost is under 1 USD a month
at the recorded traffic. Otherwise stage returns to 256 MB. Prod was 256 MB
throughout.

Measured on 2026-12-22 in stage, on the same release at both sizes, with the same
load (40 callers, 20 requests a second, 60 seconds a run, two runs 20 minutes apart)
and no failed request. Figures come from the Lambda REPORT lines. Differences and
monthly totals are computed before rounding.

- 256 MB, runs started 01:31:50 and 01:52:52 UTC: 79 cold starts in 2415 calls.
  Init Duration mean 1172.9 ms, p95 1315.6 ms, max 1907.4 ms. Billed Duration mean
  2350.8 ms cold, 78.2 ms warm. Max Memory Used 129 MB.
- 512 MB, runs started 07:38:27 and 07:59:28 UTC: 65 cold starts in 2412 calls.
  Init Duration mean 1194.3 ms, p95 1331.2 ms, max 1883.6 ms. Billed Duration mean
  1790.2 ms cold, 61.1 ms warm. Max Memory Used 129 MB.

Verdict: stage returns to 256 MB. The mean Init Duration was 21.3 ms longer at 512 MB,
so the first condition failed. The second held: compute rises from 1383 to 2141
GB-seconds a month, 0.0126 USD more at 0.0000166667 USD per GB-second (x86,
eu-west-2, read 2026-12-22). Prod stays at 256 MB.

Finding outside the rule: the mean Billed Duration fell by 560.7 ms for a cold call
and by 17.1 ms for a warm call at 512 MB. The cold gain comes after the init phase.
The rule is not changed after the result. Using this finding needs a new change with
its own rule, set before a new measurement.

## Consequences

- Two backends sit behind one port, so a later move of metrics to the OTel
  metrics SDK, or of traces to another collector, touches one adapter.
- Metrics and traces take different paths: a collector outage loses spans but not
  metrics.
- The function's IAM policy contains one `*` Resource, as described above.
- The ADOT layer version (`aws-otel-collector-amd64-ver-0-156-0:4`) is pinned and
  goes stale. Updating it is a separate change.
- Cold start grows by the collector start-up and the OTel gems. The gate above
  decides whether the increase is acceptable.
