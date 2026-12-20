# slo-definitions Specification

## Purpose
Defines the service level objectives of greeter-http in one file, `docs/slos.yaml`,
and keeps every consumer of those numbers in line with it: the CloudFormation
template, the k6 load check and greeter-docs.

## Requirements

### Requirement: docs/slos.yaml is the single source of truth for the SLOs

The repository SHALL contain `docs/slos.yaml` with `schema: greeterhq.slos.v1`
and two SLOs, `availability` and `latency_p95`. For each it SHALL state the
objective, the rolling window in days, the SLI definition and the alarm settings.
No other file SHALL state an objective, window, burn rate or alarm threshold
without a spec that checks it against this file.

#### Scenario: Availability SLO is defined

- **WHEN** `docs/slos.yaml` is parsed
- **THEN** the `availability` SLO has objective `0.999`, `window_days` `28`, the namespace `greeterHQ/greeter-http`, the metric `Requests`, a total with dimensions `Service=greeter-http`, `Stack=$STACK` and `Synthetic=false`, and a bad count with the same dimensions plus `Outcome=server_error`

#### Scenario: Latency SLO is defined

- **WHEN** `docs/slos.yaml` is parsed
- **THEN** the `latency_p95` SLO has objective `300` (milliseconds), percentile `95`, `window_days` `28`, its SLI is the API Gateway `Latency` metric in the namespace `AWS/ApiGateway` over all requests, and its description says that includes synthetic and failed requests

#### Scenario: Burn-rate alarms are defined

- **WHEN** `docs/slos.yaml` is parsed
- **THEN** the availability alarms are `fast-burn` (severity `page`, burn rate `14.4`, long window `60` minutes, short window `5` minutes) and `slow-burn` (severity `ticket`, burn rate `6`, long window `360` minutes, short window `30` minutes), and no error-ratio threshold is stored in the file

### Requirement: The availability SLI excludes synthetic traffic and counts 4xx as available

The availability SLI SHALL be the share of non-synthetic `POST /greetings` requests
that do not return a 5xx status, for one stack. The `Stack` dimension value in
`docs/slos.yaml` is the placeholder `$STACK`, replaced by the stack an alarm lives
in or a report is run for. A request counts as bad only when its metric `Outcome`
is `server_error`. A `client_error` (any other 4xx) SHALL be a good event.
Requests sent with `X-Greeter-Synthetic: true` SHALL NOT be in the SLI.

#### Scenario: A 4xx response is a good event

- **WHEN** the SLI is computed over requests that include responses `422`, `409` and `413`
- **THEN** those requests are in the total and none is in the bad count

#### Scenario: A 5xx response is a bad event

- **WHEN** the SLI is computed over requests that include a `503` response
- **THEN** that request is in the total and in the bad count

#### Scenario: Synthetic requests are not in the SLI

- **WHEN** the SLI queries are read from `docs/slos.yaml`
- **THEN** every dimension set in them has `Synthetic=false`

#### Scenario: Another stack's requests are not in the SLI

- **WHEN** the SLI queries are read from `docs/slos.yaml`
- **THEN** every dimension set in them has a `Stack` dimension

### Requirement: k6 reads an export of docs/slos.yaml, and greeter-docs reads the file

`bin/slo-export` SHALL write `perf/k6/slos.json` from `docs/slos.yaml`.
`perf/k6/slo.js` SHALL load that file with `open()` and `JSON.parse`, build its
thresholds from it, and SHALL NOT contain the objective or threshold numbers
itself. `perf/k6/slos.json` SHALL equal the export of the current
`docs/slos.yaml`. `docs/slos.yaml` SHALL stay at its path, with its `schema`
field, so greeter-docs can read it unchanged.

#### Scenario: k6 thresholds come from the export

- **WHEN** `perf/k6/slo.js` is read
- **THEN** it opens `perf/k6/slos.json`, parses it with `JSON.parse`, builds its thresholds from the parsed values, and contains no literal `300`, `0.001` or `0.999`

#### Scenario: The committed export matches docs/slos.yaml

- **WHEN** `bin/slo-export` is run with `--stdout`
- **THEN** its output equals the content of `perf/k6/slos.json`

#### Scenario: A stale export fails rspec

- **WHEN** `perf/k6/slos.json` differs from the export of `docs/slos.yaml`, for example after the latency objective in the YAML changes
- **THEN** the spec fails and says to run `bin/slo-export`

#### Scenario: The export is deterministic

- **WHEN** `bin/slo-export` is run twice on the same file
- **THEN** both outputs are identical, with a trailing newline

#### Scenario: The file declares its schema

- **WHEN** `docs/slos.yaml` is parsed
- **THEN** its `schema` is `greeterhq.slos.v1` and every SLO has a `name`

### Requirement: The root's SLO alarm inputs match docs/slos.yaml

`infra/terraform/greeter-http` SHALL read `docs/slos.yaml` and pass the
observability module `error_budget` (one minus the availability objective,
rounded to six decimal places), `fast_burn_rate` and `slow_burn_rate`, the four
`*_period` inputs (window minutes times 60) and `latency_p95_threshold_ms`.
Each value SHALL equal the module's default. Evaluation periods are module
literals, owned by greeter-infra-modules v0.1.0 and its tests.

#### Scenario: The root passes the SLO inputs to the observability module

- **WHEN** the root's `.tf` files are read
- **THEN** the `observability` module block sets `error_budget`, `fast_burn_rate`, `slow_burn_rate`, `fast_burn_long_period`, `fast_burn_short_period`, `slow_burn_long_period`, `slow_burn_short_period` and `latency_p95_threshold_ms`, each from a root local value read from `docs/slos.yaml` and none as a literal, and sets no `http_5xx_threshold`

#### Scenario: Each SLO input is derived from docs/slos.yaml

- **WHEN** `stage.tfvars` and `prod.tfvars` are each planned under the mock provider
- **THEN** `error_budget` equals one minus the `availability` objective rounded to six decimal places, `fast_burn_rate` and `slow_burn_rate` equal the `burn_rate` of the `fast-burn` and `slow-burn` alarms, each `*_long_period` and `*_short_period` equals that alarm's `long_window_minutes` or `short_window_minutes` times 60, and `latency_p95_threshold_ms` equals the `latency_p95` alarm's `threshold_ms`
- **AND** a value that differs fails the test with a message naming the input

#### Scenario: Each SLO input equals the module default

- **WHEN** `stage.tfvars` and `prod.tfvars` are each planned under the mock provider
- **THEN** `error_budget` is `0.001`, `fast_burn_rate` `14.4`, `slow_burn_rate` `6`, `fast_burn_long_period` `3600`, `fast_burn_short_period` `300`, `slow_burn_long_period` `21600`, `slow_burn_short_period` `1800` and `latency_p95_threshold_ms` `300`
- **AND** a value that differs fails the test with a message naming the input and its default
