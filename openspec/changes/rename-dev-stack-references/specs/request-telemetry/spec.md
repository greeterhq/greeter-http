## MODIFIED Requirements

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

- **WHEN** the adapter is built with `GREETER_STACK_NAME` set to `greeter-http-stage` and records a metric
- **THEN** the emitted line has `Stack` `greeter-http-stage`, and the dimension sets are `[Service, Stack, Synthetic]` and `[Service, Stack, Synthetic, Outcome]`

#### Scenario: A missing stack name is reported as unknown

- **WHEN** the adapter is built with `GREETER_STACK_NAME` unset or empty and records a metric
- **THEN** the emitted line has `Stack` `unknown`

#### Scenario: Nothing else is written to stdout

- **WHEN** the adapter handles a request while the collector is unreachable
- **THEN** every line on stdout parses as JSON with `_aws.CloudWatchMetrics`, and the OpenTelemetry SDK logger writes nothing

### Requirement: Cold start is gated on the mean Init Duration

The script `bin/cold-start-gate BEFORE AFTER` SHALL compare the mean Init Duration
in two `perf/cloudwatch_init_duration.rb` reports of `greeter-http-stage` (7 days,
`WINDOW_MINUTES=10080`). It reads the `cold starts` and `init mean` lines of each
report. The release SHALL NOT go beyond stage unless the script exits 0, and an
above-gate result SHALL stop for the owner's decision, to accept the
regression (recorded in `docs/adr/0003-telemetry-port-and-backends.md`) or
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
