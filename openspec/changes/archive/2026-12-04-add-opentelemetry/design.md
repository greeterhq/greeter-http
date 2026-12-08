# Design

## Context

See proposal.md for motivation. Current state:

- `RackApp` owns HTTP concerns and emits one stderr JSON log line per request,
  including `outcome`, `duration_ms`, `synthetic`, `name_hash` (`sha256:<hex>`
  of the raw name), `correlation_id` (the raw `X-Amzn-Trace-Id` or request id) and
  `greeter_core_version`. Error outcomes come from `ERROR_MAP` and
  `map_unexpected` (`unavailable` for `GreetingCounter::Unavailable` or an
  `Aws::*::Errors::ServiceError`).
- `LambdaHandler#call(event:, context:)` translates the API Gateway event and
  has no per-invocation hook.
- `GreeterHttp::App` is the only composition root. `GreetAndCount` cannot tell a
  422 from a 503, so request-level outcome lives in `RackApp`.
- `Gemfile` and `Gemfile.lock` already contain the OpenTelemetry gem edits
  (`opentelemetry-sdk`, `opentelemetry-exporter-otlp`, `opentelemetry-propagator-xray`).
  They are the owner's. No install task is part of this change.
- `Tracing: Active` is already on, so X-Ray owns the Lambda segment and the
  application span is its child.
- Existing specs construct `RackApp` and `LambdaHandler` without telemetry and
  must stay green unedited.

## Goals / Non-Goals

**Goals:**
- A `Telemetry` port, two adapters, one contract spec.
- Spans through OTel and SLO metrics through EMF.
- Telemetry can never change a response.

**Non-Goals:**
- A generic telemetry facade (metrics through OTel, other signals, sampling config).
- Changing `perf/cloudwatch_init_duration.rb`.
- Automating the cold-start gate in CD.

## Decisions

### 1. Port

`GreeterHttp::Ports::Telemetry` is an abstract class (`NotImplementedError`),
like `Ports::GreetingCounter`:

```
in_span(name, attributes: {}) { |span| ... }   # span: set(key, value), record_error(type); returns the block's value
count(metric, value: 1, attributes: {})
record(metric, value:, attributes: {})
invocation(carrier:) { ... }                    # called only by LambdaHandler; returns the block's value
```

- `span.record_error(type)` sets span status ERROR and the attribute `error.type`
  to `type`. `RackApp` passes the outcome code (`unavailable`, `internal_error`),
  never an exception message. It does not use `set('error', true)`.
- `invocation(carrier:)` extracts the trace parent, runs the block with that
  parent as the current context, and force-flushes in an `ensure`. The block's
  value is returned and its exception, if any, propagates after the flush. If
  the adapter's own setup fails, the block still runs exactly once.
- `RackApp` takes `telemetry:` and `LambdaHandler` takes `telemetry:`. Both
  default to `InMemoryTelemetry.new`. There are no nil checks anywhere. This
  keeps existing specs green (they build both without telemetry) and avoids a
  third adapter. Only `app.rb` supplies `OpenTelemetryTelemetry`.
  A default inside an adapter file names a concrete adapter outside `app.rb`.
  This is allowed: the owner confirmed `spec/architecture_spec.rb` skips every
  file under `lib/greeter_http/adapters/`. Task 1.5a appends `InMemoryTelemetry`
  and `OpenTelemetryTelemetry` to its `CONCRETE_ADAPTERS` list so the rule
  covers them everywhere else.
- `GreetAndCount` is unchanged. The architecture spec asserts the application
  layer never calls `invocation` and that only `lambda_handler.rb` does.

Alternatives rejected: instrumenting `GreetAndCount` (cannot see 400/413/422/503
mapping); an `after_invocation:` callable and a reserved attributes key for the
trace header (hidden conventions on a three-method port); letting an exception
cross `in_span` to get ERROR (it would mark a 422 as an error).

### 2. Outcome vocabulary

- Span `outcome` reuses the existing log outcome (`created`, `replayed`,
  `invalid_name`, `unavailable`, plus the other existing codes).
- Metric `Outcome` comes from the response status only: `201` created, `200`
  replayed, other `4xx` client_error, `5xx` server_error. Anything else counts
  as `server_error`.
- `Synthetic` is `"true"` or `"false"`, from the same check as `RackApp#synthetic?`.
- A 404 route miss emits metrics as `client_error` and has no `greeting.create` span.
- Span attributes set by `RackApp`: `outcome`, `greeter_core_version`,
  `name_hash`, `synthetic`, and `error.type` through `record_error`. Nothing else.
  The `Idempotency-Key` is never passed to telemetry.

### 3. Composition

- `App.build(..., telemetry: Adapters::InMemoryTelemetry.new)` and `build_from_env`
  default to the in-memory adapter, so local runs and specs need no collector.
- `App.build_handler` builds one `OpenTelemetryTelemetry`, passes it to `build`
  and to `LambdaHandler.new(app:, telemetry:)`. It accepts an injected
  `telemetry:` for tests. Constructing the adapter opens no network connection.
- No null adapter: the two requested adapters only.

### 4. OpenTelemetry adapter

- Tracer provider resource: `service.name = greeter-http`,
  `service.version = GreeterHttp::VERSION`, set in code so `OTEL_SERVICE_NAME`
  or an incoming header cannot override them for this provider.
- OTLP/HTTP exporter to `http://localhost:4318` (`OTEL_EXPORTER_OTLP_ENDPOINT`
  from SAM, same value), batch span processor, X-Ray propagator.
- `invocation`: parent from `ENV['_X_AMZN_TRACE_ID']`, else the carrier's
  `X-Amzn-Trace-Id` (case-insensitive key; the HTTP API lowercases them). A
  value longer than 1,024 characters or malformed is ignored, that is treated as
  absent, so an ignored variable falls back to the header and, with neither,
  the span is a root span. The result is only a span context (trace id, parent
  id, sampled). Then `force_flush` runs in `ensure` with the constant
  `FLUSH_TIMEOUT_MS = 1_000` (converted to seconds for the SDK call). Reason:
  the collector is the ADOT extension on `localhost` in the same sandbox, so a
  healthy flush is a local call taking milliseconds. One second is far above
  that and bounds the extra latency an unreachable or stuck collector can add
  to each invocation.
- Every public method rescues `StandardError`, runs the block regardless, and
  never raises telemetry errors.
- SDK logging: `OpenTelemetry.logger` is set to a null logger (the SDK default
  writes to stdout, which would mix with EMF lines). `OpenTelemetry.error_handler`
  is set to a handler that logs one line per invocation (flag reset in
  `invocation`) with the error class and a fixed message, to the injected stderr
  logger. It never logs `e.message`, URLs, headers or bodies.
- `error.type`/`record_error` maps to `span.status = Status.error` and the
  `error.type` attribute.

### 5. EMF metrics

`count` and `record` write one JSON line to an injected `io:` (default `$stdout`,
`sync = true`) per call. Shape:

```json
{"_aws":{"Timestamp":1700000000000,"CloudWatchMetrics":[{"Namespace":"greeterHQ/greeter-http",
"Dimensions":[["Service","Synthetic"],["Service","Synthetic","Outcome"]],
"Metrics":[{"Name":"Requests","Unit":"Count"}]}]},
"Service":"greeter-http","Synthetic":"false","Outcome":"created","Requests":1}
```

`Duration` uses `"Unit":"Milliseconds"`; an unknown metric gets `None`. Timestamps
come from the injected clock. The adapter is stateless between calls, so there is
nothing to flush for metrics. Batching two metrics in one line is rejected: the
port is call-per-metric.

### 6. SAM and collector

`GreeterFunction` in `infra/template.yaml`:

```yaml
Layers:
  - !Sub arn:aws:lambda:${AWS::Region}:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4
Environment:
  Variables:
    OPENTELEMETRY_COLLECTOR_CONFIG_URI: /var/task/collector.yaml
    OTEL_SERVICE_NAME: greeter-http
    OTEL_EXPORTER_OTLP_ENDPOINT: http://localhost:4318
Policies:
  # existing DynamoDB + KMS statements unchanged, plus:
  - Version: '2012-10-17'
    Statement:
      - Effect: Allow
        Action:
          - xray:PutTraceSegments
          - xray:PutSpans
          - xray:PutSpansForIndexing
        Resource: '*'
```

The managed policy `CloudWatchLambdaApplicationSignalsExecutionRolePolicy` is not used.
The layer is the `amd64` build, so the function stays on `x86_64`.
`CodeUri: ../` puts `collector.yaml` at `/var/task/collector.yaml`.

`collector.yaml` (the plain URL is the intended value):

```yaml
extensions:
  sigv4auth:
    region: ${env:AWS_REGION}
    service: xray
receivers:
  otlp:
    protocols:
      http:
        endpoint: localhost:4318
exporters:
  otlp_http:
    compression: gzip
    traces_endpoint: https://xray.${env:AWS_REGION}.amazonaws.com/v1/traces
    auth:
      authenticator: sigv4auth
service:
  extensions: [sigv4auth]
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [otlp_http]
```

### 7. Accepted finding: `Resource: '*'` on the X-Ray statement

The repo rule says no `*` in Action or Resource, and `bin/iam-check` enforces
it. The X-Ray write actions (`PutTraceSegments`, `PutSpans`,
`PutSpansForIndexing`) support no resource types, so `*` is the narrowest
possible Resource. The statement has no Condition and is limited by its three
actions. A `aws:ResourceAccount` condition was considered and dropped: these
actions have no resource types and always write to the caller's own account, so
the condition restricts nothing, and if the key is absent from the request
context for these actions it would silently deny trace writes. Consequences:

- `bin/iam-check` is extended with exactly one exception: a statement whose
  actions are exactly those three X-Ray actions with Resource `*`. Any other
  `*` Resource, and the same statement with an extra action, still fail. This is
  new work with its own red spec (`spec/bin/iam_check_spec.rb`).
- If checkov flags the statement, a `Metadata.checkov.skip` with this rationale
  is added for that one check on `GreeterFunction`, as for the existing skips.
  Any other finding stops the work.
- The finding is recorded in ADR 0003 (Consequences).
- After the dev deploy, confirm spans reach X-Ray (no AWS command is run by
  this change). If they do not, stop and ask the owner.
- `Tracing: Active` already adds an AWS-managed X-Ray write policy to the
  function role through SAM, so `xray:PutTraceSegments` may be granted twice.
  Harmless.

### 8. Cold start gate

Measurement uses `perf/cloudwatch_init_duration.rb`, run by the owner. This
change does not run it or any AWS command and does not edit the script. The
script defaults to a `sam-app` stack that no longer exists, so it must be run
with `STACK=greeter-http-dev` (and the right `AWS_PROFILE` and `AWS_REGION`).

Baseline, measured 2026-12-03 with the script:

| Stack | Window | Cold starts | Min / max (ms) | Mean (ms) | p95 (ms) | Use |
|---|---|---|---|---|---|---|
| greeter-http-dev | 7 days | 91 | 458.5 / 1434.6 | 670.1 | 1259.3 | **Gate baseline** |
| greeter-http-prod | 7 days | 160 | 458.6 / 1419.4 | 759.7 | 1294.6 | Information only |
| greeter-http-dev | 24 h | 15 | not given | 658.4 | not given | Too few samples, kept for the record |
| greeter-http-prod | 24 h | 22 | not given | 749.8 | not given | Too few samples, kept for the record |

Gate: `bin/cold-start-gate BEFORE AFTER` (new, standard-library Ruby) reads the
`cold starts` and `init mean` lines of two reports of `greeter-http-dev`. The
baseline covers 7 days (`WINDOW_MINUTES=10080`); the after report covers only
the time since the deploy (see "After measurement"). The baseline report is
`tmp/cold-start-before-dev.txt` (a copy is the fixture
`spec/fixtures/cold_start/before-dev.txt`). Exit codes:

| Exit | Output | When |
|---|---|---|
| 0 | `PASS` | after-mean <= before-mean + 50 ms (at 0.1 ms precision: with this baseline, 720.1 passes and 720.2 stops) |
| 1 | `STOP` with both means | after-mean is more than 50 ms above before-mean |
| 2 | `INSUFFICIENT` | either report has fewer than 50 cold starts |
| 3 | `ERROR` (stderr) | wrong number of arguments, a report that cannot be read, or a report with no `cold starts` or `init mean` line |

On `STOP` the release does not go beyond dev until the owner decides: accept it
and record why in `docs/adr/0003-telemetry-port-and-backends.md`, or change the
design. The script is a manual post-release step, not part of CD.

The ADOT collector runs as a Lambda extension, so its start-up counts toward
Init Duration. That is the main expected cost, together with requiring the OTel gems.

After measurement: only cold starts after the deploy count. `WINDOW_MINUTES` is
the number of minutes since Deploy dev finished (2026-12-04T12:30:56Z). Run no
earlier than 2026-12-08T12:31Z. If `bin/cold-start-gate` exits 2, run it again a
day later.

```
STACK=greeter-http-dev WINDOW_MINUTES=<minutes since 2026-12-04T12:30:56Z> bundle exec ruby perf/cloudwatch_init_duration.rb > tmp/cold-start-after-dev.txt
bin/cold-start-gate tmp/cold-start-before-dev.txt tmp/cold-start-after-dev.txt
```

and record the result here and in ADR 0003:

| Measurement | Cold starts | Mean (ms) | p95 (ms) | Date | Gate result |
|---|---|---|---|---|---|
| After | 136 | 1097.2 | 1242.0 | 2026-12-08 (5,770 min since 2026-12-04T12:30:56Z) | STOP, accepted by the owner (ADR 0003) |

Holding the release means not promoting to prod. No CD workflow change is part
of this change (assumption). Nothing passes automatically: a `STOP` or
`INSUFFICIENT` result waits for the owner.

Fallback designs if over the gate: build the tracer provider lazily on the
first `in_span`, require the OTel gems lazily, or trim collector config.

### 9. ADR

`docs/adr/0003-telemetry-port-and-backends.md` has Status, Context, Decision,
Consequences headings (required by `spec/docs/adr_spec.rb`). Decision: OTel for
traces because X-Ray and the ADOT layer take OTLP and spans join the Lambda
trace; EMF for SLO metrics because it needs no API call, adds no collector
dependency and works while the collector is frozen or down. Consequences: two
backends behind one port, the accepted `*` finding from Decision 7, and the
cold-start gate outcome (including any accepted regression).

## Security review

Performed against this design (no `#security-review` skill is installed in this
workspace, so it was done by reading the design and the current code).

1. **Raw name and Idempotency-Key.** Span attributes are fixed to `outcome`,
   `greeter_core_version`, `name_hash`, `synthetic`, `error.type`; metric
   attributes are `Synthetic` and `Outcome`. `RackApp` never passes the key or
   name to telemetry, and `error.type` is a code, not an exception message.
   Specs scan every span, EMF line and log line for the name and a key value in
   created, replayed, invalid, key-reuse and unavailable cases. Telemetry does
   not reuse the existing log field `error`. Existing issues are listed under
   "Known existing issues".
2. **Trace header injection.** The header and `_X_AMZN_TRACE_ID` only go to the
   X-Ray propagator and yield a span context. They are never copied to
   attributes, and `service.name` and `service.version` are set in code. The
   header is client-controlled, so the Lambda-provided environment variable has
   priority, the header is only a fallback, and values over 1,024 characters
   are ignored. Accepted low-impact finding, recorded for ADR 0003: with the
   variable unset, a client could force `Sampled=1` through the header and
   increase trace volume.
   The existing `correlation_id` log field still logs the raw header (JSON-encoded,
   so no log injection, but unbounded length); unchanged.
3. **Collector exposure.** The receiver binds `localhost:4318`, the only receiver.
   The collector runs inside the function's own execution environment, so
   nothing outside the sandbox can reach it. Only code in the function can send
   spans, which is inside the trust boundary. Traces leave only to the
   regional X-Ray OTLP endpoint over HTTPS with SigV4. A spec parses
   `collector.yaml` for this.
4. **Export failure logging.** Exporter and Net::HTTP errors can include URLs,
   response bodies or configured headers. The error handler logs only the error
   class and a fixed message, once per invocation. The SDK logger is null so
   debug output never reaches stdout or stderr. SAM sets no
   `OTEL_EXPORTER_OTLP_HEADERS`, so no credential is configured to leak, and a
   spec feeds an error carrying URL, header and body text and asserts none appear.
5. **Inline IAM statement.** Three X-Ray write actions only, no read or
   sampling actions, `*` Resource unavoidable and no Condition (Decision 7).
   Findings: (a) `bin/iam-check` must be updated for one exact exception, with
   specs that other wildcards and extra actions still fail; (b) a post-deploy
   check that spans reach X-Ray is required; (c) CD role: checked by the owner, no
   change needed. `infra/cd-deploy-policy.json` already grants `iam:PutRolePolicy`
   on `role/greeter-http-dev-*` and `role/greeter-http-prod-*`, which covers the
   new inline statement, and `lambda:GetLayerVersion` on `*`, which covers the
   ADOT layer in account `901920570463`. The live policy on `greeter-http-cd-deploy`
   matches the file. This change does not edit `infra/cd-deploy-policy.json`.

## Risks / Trade-offs

- [Cold start] Extension start-up and gem loading raise Init Duration. → Gate in Decision 8, fallback designs listed.
- [Trace writes denied or absent] See Decision 7. → Post-deploy check, stop and ask on failure.
- [Layer ARN `:4` and `0-156-0` go stale] → Out of scope, noted in the ADR.
- [Unreachable collector] Each invocation waits up to `FLUSH_TIMEOUT_MS`. → 1,000 ms, one log line.
- [In-memory default in adapters] A missed wire-up silently records to memory only, and `RackApp` and `LambdaHandler` name a concrete adapter in their defaults. → `build_handler` spec asserts the OTel adapter is wired; `architecture_spec.rb` skips `adapters/`, so this is allowed (Decision 1).
- [InMemoryTelemetry accumulates entries] Memory grows for the process lifetime. → Local and test use only; the Lambda path always injects the OTel adapter.

## Known existing issues

Out of scope for this change, listed so they are not lost:

- `name_hash` is an unsalted SHA-256 of a low-entropy value, so common names can be guessed from it.
- The existing log field `error` writes `err.message` of unexpected errors, which could carry data from a storage error.
- The existing `correlation_id` log field writes the raw `X-Amzn-Trace-Id` value, unbounded in length.

## Release evidence

- Released as v0.5.24 at commit df0d285, CD run 47334609723.
- Deploy dev finished 2026-12-04T12:30:56Z. Deploy prod finished 2026-12-04T12:39:01Z. Prod was approved by adambonsu.
- The log group `aws/spans` holds `greeting.create` spans with `outcome` and `greeter_core_version` 0.1.3.
- A Logs Insights search in `aws/spans` for the test name "otel check" found 0 hits.
- In both functions the collector loads `/var/task/collector.yaml` and listens on 127.0.0.1:4318, with no export errors.
- X-Ray trace summaries were empty. Transaction Search indexes only a sample of spans by default, so empty summaries do not show that spans are missing.
- The cold-start After measurement is pending (earliest 2026-12-08T12:31Z); see Decision 8.
