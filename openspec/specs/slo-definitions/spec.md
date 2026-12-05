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

### Requirement: The template's alarm thresholds match docs/slos.yaml

A spec SHALL read `docs/slos.yaml` and `infra/template.yaml` and SHALL fail when
the template disagrees with the file. For each burn-rate alarm the expected
error-ratio threshold is the burn rate times one minus the objective, and the
expected period is the window in seconds. The latency alarm threshold SHALL equal
the latency objective. Every metric query SHALL carry the `Stack` dimension set
to the reference to `AWS::StackName`.

#### Scenario: Matching template passes

- **WHEN** the template's four burn-rate alarms have thresholds `0.0144`, `0.0144`, `0.006` and `0.006` with periods `3600`, `300`, `21600` and `1800` seconds, and `HttpLatencyP95Alarm` has threshold `300`
- **THEN** the spec passes

#### Scenario: A disagreeing burn-rate threshold fails rspec

- **WHEN** the template's fast-burn one-hour alarm has threshold `0.0288` while `docs/slos.yaml` implies `0.0144`
- **THEN** the spec fails and names the alarm, the template value and the expected value

#### Scenario: A disagreeing latency threshold fails rspec

- **WHEN** `HttpLatencyP95Alarm` has threshold `1000` while `docs/slos.yaml` states `300`
- **THEN** the spec fails and names the alarm, `1000` and `300`

#### Scenario: A disagreeing window fails rspec

- **WHEN** an alarm's period does not equal its window in `docs/slos.yaml`, or the file defines an alarm the template does not
- **THEN** the spec fails and names the alarm

#### Scenario: A query without the stack dimension fails rspec

- **WHEN** a burn-rate alarm query has no `Stack` dimension, or a `Stack` value other than the reference to `AWS::StackName`
- **THEN** the spec fails and names the alarm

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
