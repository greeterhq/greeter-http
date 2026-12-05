# request-telemetry Specification

## Purpose

Defines the telemetry greeter-http emits for each request: the greeting.create
span and the Requests and Duration metrics, how they reach X-Ray and
CloudWatch, and the guarantees around them: no raw guest name or idempotency
key in any signal, no request failed by telemetry, and a gate on cold-start
cost.

## Requirements

### Requirement: Telemetry is an outbound port with interchangeable adapters

The system SHALL expose telemetry through a `Telemetry` port with
`in_span(name, attributes: {}) { |span| ... }`, `count(metric, value: 1, attributes: {})`,
`record(metric, value:, attributes: {})` and `invocation(carrier:) { ... }`. The
span handle yielded by `in_span` SHALL offer `set(key, value)` and
`record_error(type)`. Every adapter SHALL satisfy one shared port contract, and
concrete adapters SHALL be named only in the composition root.

#### Scenario: In-memory adapter satisfies the port contract

- **WHEN** the shared telemetry contract examples run against `InMemoryTelemetry`
- **THEN** all examples pass, including the `invocation` examples

#### Scenario: OpenTelemetry adapter satisfies the port contract

- **WHEN** the shared telemetry contract examples run against `OpenTelemetryTelemetry` with an in-memory span exporter and a captured stdout
- **THEN** all examples pass, including the `invocation` examples

#### Scenario: Application code does not name concrete telemetry adapters

- **WHEN** the architecture spec scans `lib/`
- **THEN** outside `lib/greeter_http/adapters/`, only `lib/greeter_http/app.rb` references `InMemoryTelemetry` or `OpenTelemetryTelemetry` (both are in `CONCRETE_ADAPTERS`), nothing under `lib/greeter_http/application/` or `lib/greeter_http/ports/` references either, and greeter-core is unchanged

#### Scenario: Application layer never calls invocation

- **WHEN** the architecture spec scans `lib/greeter_http/application/`
- **THEN** no file calls `invocation`, and within `lib/` only `lib/greeter_http/adapters/lambda_handler.rb` calls it

#### Scenario: Adapters default to the in-memory telemetry

- **WHEN** `RackApp` or `LambdaHandler` is constructed without a `telemetry:` argument
- **THEN** it uses an `InMemoryTelemetry` instance and makes no nil check on telemetry

#### Scenario: Default build uses the in-memory adapter

- **WHEN** `GreeterHttp::App.build` is called without a `telemetry:` argument
- **THEN** the composed Rack app uses an `InMemoryTelemetry` instance

#### Scenario: Lambda handler is wired with the OpenTelemetry adapter

- **WHEN** `GreeterHttp::App.build_handler` is called without a `telemetry:` argument
- **THEN** the handler and the Rack app it wraps share one `OpenTelemetryTelemetry` instance

### Requirement: A greeting request is traced with its outcome

The system SHALL wrap each `POST /greetings` request in a span named
`greeting.create` that records the attributes `outcome` and
`greeter_core_version`. When the response is a server-side failure, the span
SHALL call `record_error(type)`, which sets span status ERROR and the attribute
`error.type`.

#### Scenario: Created greeting

- **WHEN** a client sends a valid greeting request with a fresh idempotency key and the response is `201 Created`
- **THEN** the `greeting.create` span has `outcome` = `created` and `greeter_core_version` equal to the composed greeter-core version, and no error is recorded

#### Scenario: Replayed greeting

- **WHEN** a client repeats a greeting request with the same idempotency key and name and the response is `200 OK`
- **THEN** the `greeting.create` span has `outcome` = `replayed`

#### Scenario: Invalid name

- **WHEN** a client sends a name rejected with `422` and `{"error":"invalid_name"}`
- **THEN** the `greeting.create` span has `outcome` = `invalid_name`, no error is recorded, and no counter write happens

#### Scenario: Storage unavailable

- **WHEN** the greeting counter raises a transient storage failure and the response is `503` with a `Retry-After` header
- **THEN** the `greeting.create` span has `outcome` = `unavailable`, status ERROR and `error.type` = `unavailable`

#### Scenario: Error type carries no message text

- **WHEN** a storage failure whose exception message contains a guest name is recorded on the span
- **THEN** `error.type` is the outcome code and neither the exception message nor the guest name appears on the span

### Requirement: Every request emits Requests and Duration metrics

The system SHALL emit, for every request, a `Requests` count of 1 and a
`Duration` value in milliseconds. Each carries `Outcome` in `created`,
`replayed`, `client_error`, `server_error` (response `201`, `200`, other `4xx`,
`5xx`) and `Synthetic` in `true`, `false`, taken from the `X-Greeter-Synthetic`
request header.

#### Scenario: Created request

- **WHEN** a request returns `201 Created` without the `X-Greeter-Synthetic` header
- **THEN** `Requests` is counted once and `Duration` is recorded, both with `Outcome` = `created` and `Synthetic` = `false`

#### Scenario: Replayed synthetic request

- **WHEN** a request with `X-Greeter-Synthetic: true` returns `200 OK`
- **THEN** both metrics carry `Outcome` = `replayed` and `Synthetic` = `true`

#### Scenario: Client error

- **WHEN** a request returns `422`, `400`, `409` or `413`
- **THEN** both metrics carry `Outcome` = `client_error`

#### Scenario: Server error

- **WHEN** a request returns `503`
- **THEN** both metrics carry `Outcome` = `server_error`

#### Scenario: Invalid name writes no counter

- **WHEN** a request is rejected with `422` and `{"error":"invalid_name"}`
- **THEN** the greeting counter receives no write and `Requests` is still counted once with `Outcome` = `client_error`

### Requirement: Metrics are emitted as CloudWatch EMF lines

The Lambda adapter SHALL write each metric as one JSON line on stdout with an
`_aws.CloudWatchMetrics` block, namespace `greeterHQ/greeter-http`, and
dimension sets `[Service, Stack, Synthetic]` and `[Service, Stack, Synthetic, Outcome]`,
with `Service` = `greeter-http` and `Stack` = the value of the environment
variable `GREETER_STACK_NAME`, or `unknown` when it is unset or empty.

#### Scenario: EMF line shape

- **WHEN** the adapter records `Requests` and `Duration` for a request
- **THEN** each emitted stdout line parses as JSON, contains `_aws.CloudWatchMetrics` with the namespace and both dimension sets, and carries the metric value and dimension values as top-level keys

#### Scenario: Stack comes from the environment

- **WHEN** the adapter is built with `GREETER_STACK_NAME` set to `greeter-http-dev` and records a metric
- **THEN** the emitted line has `Stack` `greeter-http-dev`, and the dimension sets are `[Service, Stack, Synthetic]` and `[Service, Stack, Synthetic, Outcome]`

#### Scenario: A missing stack name is reported as unknown

- **WHEN** the adapter is built with `GREETER_STACK_NAME` unset or empty and records a metric
- **THEN** the emitted line has `Stack` `unknown`

#### Scenario: Nothing else is written to stdout

- **WHEN** the adapter handles a request while the collector is unreachable
- **THEN** every line on stdout parses as JSON with `_aws.CloudWatchMetrics`, and the OpenTelemetry SDK logger writes nothing

### Requirement: Telemetry never contains the raw guest name or idempotency key

Spans, metric lines and log lines SHALL NOT contain the raw guest name or the
`Idempotency-Key` value. Where a guest is correlated, the system SHALL use the
existing SHA-256 `name_hash`.

#### Scenario: Name absent from every signal

- **WHEN** a request is handled for the name `"Alice Bonsu"` (created, replayed, invalid and unavailable cases)
- **THEN** no span attribute, EMF line or log line contains `Alice Bonsu`, and the span carries `name_hash` of the form `sha256:<hex>`

#### Scenario: Idempotency key absent from every signal

- **WHEN** a request is handled with `Idempotency-Key: key-4f1c9a` (created, replayed, key reuse and unavailable cases)
- **THEN** no span attribute, EMF line or log line contains `key-4f1c9a`

### Requirement: Telemetry failures never fail a request

The system SHALL still return the normal response when the collector is
unreachable or any telemetry call raises. Export failures SHALL be logged at
most once per invocation, SHALL NOT be raised, and the log line SHALL contain
only the error class and a fixed message.

#### Scenario: Collector unreachable

- **WHEN** the OTLP endpoint refuses connections and a valid greeting request is handled
- **THEN** the response is `201 Created` and exactly one export-failure log line is written for the invocation

#### Scenario: Export failure log is sanitised

- **WHEN** the exporter raises an error whose message contains the endpoint URL, a header value, a credential and a request body fragment
- **THEN** exactly one log line is written, containing the error class and a fixed message, and no header, credential, URL or request body text

#### Scenario: Telemetry adapter raises

- **WHEN** the telemetry adapter raises while recording a metric
- **THEN** the response status and body are unchanged

### Requirement: Each Lambda invocation takes its trace parent and is flushed

`LambdaHandler` SHALL run every invocation inside `telemetry.invocation(carrier:)`,
passing the event headers as the carrier. The adapter SHALL take the trace
parent from `ENV['_X_AMZN_TRACE_ID']`, falling back to the `X-Amzn-Trace-Id`
carrier header, and SHALL force-flush the tracer provider in an `ensure` before
returning, including when the block raises or returns an error response.

#### Scenario: Parent from the Lambda environment

- **WHEN** `_X_AMZN_TRACE_ID` carries a trace id and parent id and the carrier has a different `X-Amzn-Trace-Id`
- **THEN** the `greeting.create` span has the trace id and parent span id from the environment variable

#### Scenario: Parent from the header when the variable is unset

- **WHEN** `_X_AMZN_TRACE_ID` is unset and the carrier has an `X-Amzn-Trace-Id` header with a trace id and parent id
- **THEN** the `greeting.create` span has the trace id and parent span id from the header

#### Scenario: No parent available

- **WHEN** neither the variable nor the header is present
- **THEN** the `greeting.create` span is a root span and the request succeeds

#### Scenario: Over-length trace value is ignored

- **WHEN** `_X_AMZN_TRACE_ID` or the `X-Amzn-Trace-Id` header is longer than 1,024 characters
- **THEN** that value is treated as absent (so an ignored variable falls back to the header), no parent is taken from it, and the request succeeds

#### Scenario: Malformed trace value is ignored

- **WHEN** `_X_AMZN_TRACE_ID` or the `X-Amzn-Trace-Id` header is not a valid X-Ray trace header
- **THEN** that value is treated as absent, no parent is taken from it, and the request succeeds

#### Scenario: Flush is bounded

- **WHEN** an invocation ends
- **THEN** the tracer provider is force-flushed with the adapter's `FLUSH_TIMEOUT_MS` (1,000 ms)

#### Scenario: Flush after a successful invocation

- **WHEN** the Lambda handler finishes an invocation returning `201`
- **THEN** the tracer provider has been force-flushed before the handler returned

#### Scenario: Flush after an error response

- **WHEN** the Lambda handler finishes an invocation returning `503`
- **THEN** the tracer provider has been force-flushed before the handler returned

#### Scenario: Flush when the app raises

- **WHEN** the wrapped app raises during an invocation
- **THEN** the tracer provider is force-flushed and the exception propagates unchanged

### Requirement: Trace headers cannot inject telemetry content

The `X-Amzn-Trace-Id` header and `_X_AMZN_TRACE_ID` value SHALL influence only
the span's trace id, parent span id and sampled flag. They SHALL NOT become span
or metric attributes, and SHALL NOT change `service.name` or `service.version`.

#### Scenario: Hostile trace header

- **WHEN** the `X-Amzn-Trace-Id` header is `Root=1-5759e988-bd862e3fe1be46a994272793;Parent=53995c3f42cd8ad8;Sampled=1;service.name=evil;outcome=forged`
- **THEN** the span's attributes contain neither `evil` nor `forged`, and the resource `service.name` is `greeter-http`

### Requirement: The function role gains only the X-Ray write statement

The function role SHALL gain exactly one new permission statement in the
function's inline policy: Action `xray:PutTraceSegments`, `xray:PutSpans`,
`xray:PutSpansForIndexing`; Resource `*`; no Condition. The AWS managed policy
`CloudWatchLambdaApplicationSignalsExecutionRolePolicy` SHALL NOT be attached.
`bin/iam-check` SHALL allow exactly one exception to its wildcard rule: a
statement whose actions are exactly those three X-Ray actions with Resource `*`.

#### Scenario: Inline statement as specified

- **WHEN** the SAM template is parsed
- **THEN** `GreeterFunction` has the layer `arn:aws:lambda:${AWS::Region}:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4`, the environment variables `OPENTELEMETRY_COLLECTOR_CONFIG_URI=/var/task/collector.yaml`, `OTEL_SERVICE_NAME=greeter-http` and `OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318`, and an inline statement with exactly the three actions, Resource `*` and no Condition

#### Scenario: No managed policy attached

- **WHEN** the SAM template is parsed
- **THEN** no entry in `GreeterFunction` `Policies` is a managed policy ARN

#### Scenario: Function role gains no other new permission

- **WHEN** the function's `Policies` block is compared with the block before this change
- **THEN** the only difference is the one X-Ray statement and the existing DynamoDB and KMS statements are unchanged

#### Scenario: iam-check accepts the X-Ray statement

- **WHEN** `bin/iam-check` runs on the updated template
- **THEN** it exits 0

#### Scenario: iam-check rejects any other wildcard Resource

- **WHEN** `bin/iam-check` runs on a template where a statement other than the X-Ray statement has `Resource: '*'`
- **THEN** it exits 1 and names the offending statement

#### Scenario: iam-check rejects the X-Ray statement with an extra action

- **WHEN** `bin/iam-check` runs on a template where the X-Ray statement has `Resource: '*'` and a fourth action
- **THEN** it exits 1 and names the offending statement

### Requirement: The collector listens on localhost only

The ADOT collector configuration SHALL bind its OTLP receiver to `localhost:4318`
and SHALL export traces only to the regional X-Ray OTLP endpoint with SigV4
authentication.

#### Scenario: Collector configuration

- **WHEN** `collector.yaml` is parsed
- **THEN** the OTLP http receiver endpoint is `localhost:4318`, no receiver endpoint contains `0.0.0.0` or an empty host, `traces_endpoint` is `https://xray.${env:AWS_REGION}.amazonaws.com/v1/traces`, and the exporter authenticator is `sigv4auth`

### Requirement: Cold start is gated on the mean Init Duration

The script `bin/cold-start-gate BEFORE AFTER` SHALL compare the mean Init Duration
in two `perf/cloudwatch_init_duration.rb` reports of `greeter-http-dev` (7 days,
`WINDOW_MINUTES=10080`). It reads the `cold starts` and `init mean` lines of each
report. The release SHALL NOT go beyond dev unless the script exits 0, and an
above-gate result SHALL stop for the owner's decision, either to accept the
regression (recorded in `docs/adr/0003-telemetry-port-and-backends.md`) or to
change the design.

#### Scenario: After-mean within 50 ms of the baseline

- **WHEN** `bin/cold-start-gate` runs on a before report (91 cold starts, mean 670.1 ms) and an after report (60 cold starts, mean 720.1 ms)
- **THEN** it prints `PASS` and exits 0

#### Scenario: After-mean more than 50 ms above the baseline

- **WHEN** `bin/cold-start-gate` runs on a before report (mean 670.1 ms) and an after report (60 cold starts, mean 720.2 ms)
- **THEN** it prints `STOP` with both means (670.1 and 720.2) and exits 1

#### Scenario: Fewer than 50 cold starts in either report

- **WHEN** `bin/cold-start-gate` runs on a before report and an after report with 49 cold starts (mean 650.0 ms)
- **THEN** it prints `INSUFFICIENT` and exits 2, whatever the means are

### Requirement: The function is told its stack name

`infra/template.yaml` SHALL set the environment variable `GREETER_STACK_NAME` on
`GreeterFunction` to the reference to `AWS::StackName`, so each stack's metrics
carry that stack's name.

#### Scenario: Template sets the stack name

- **WHEN** the SAM template is parsed
- **THEN** `GreeterFunction` has the environment variable `GREETER_STACK_NAME` with the value `!Ref AWS::StackName`
