## MODIFIED Requirements

### Requirement: The template's alarm thresholds match docs/slos.yaml

A spec SHALL read `docs/slos.yaml` and `infra/template.yaml` and SHALL fail when
the template disagrees with the file. For each burn-rate alarm the expected
error-ratio threshold is the burn rate times one minus the objective, and the
expected period is the window in seconds. The `Threshold` written on
`HttpLatencyP95Alarm` SHALL equal the `threshold_ms` of the latency SLO's alarm in
`docs/slos.yaml`; a reference or any value other than that number fails. The spec
SHALL also fail when the template defines a `Latencyp95ThresholdMs` parameter. Every
metric query SHALL carry the `Stack` dimension set to the reference to
`AWS::StackName`.

#### Scenario: Matching template passes

- **WHEN** the template's four burn-rate alarms have thresholds `0.0144`, `0.0144`, `0.006` and `0.006` with periods `3600`, `300`, `21600` and `1800` seconds, and `HttpLatencyP95Alarm` has the literal threshold `300`
- **THEN** the spec passes

#### Scenario: A disagreeing burn-rate threshold fails rspec

- **WHEN** the template's fast-burn one-hour alarm has threshold `0.0288` while `docs/slos.yaml` implies `0.0144`
- **THEN** the spec fails and names the alarm, the template value and the expected value

#### Scenario: A disagreeing latency threshold fails rspec

- **WHEN** `HttpLatencyP95Alarm` has the literal threshold `1000` while `docs/slos.yaml` states `300`
- **THEN** the spec fails and names the alarm, `1000` and `300`

#### Scenario: The latency threshold is compared with threshold_ms

- **WHEN** `docs/slos.yaml` gives the latency SLO's alarm a `threshold_ms` and `HttpLatencyP95Alarm` has a `Threshold`
- **THEN** the spec compares the alarm's literal `Threshold` with that `threshold_ms`, and a `Threshold` that is a reference instead of a number fails and names the alarm

#### Scenario: A reappearing latency threshold parameter fails rspec

- **WHEN** the template defines a parameter named `Latencyp95ThresholdMs`, even with default `300`
- **THEN** the spec fails and names the parameter

#### Scenario: A disagreeing window fails rspec

- **WHEN** an alarm's period does not equal its window in `docs/slos.yaml`, or the file defines an alarm the template does not
- **THEN** the spec fails and names the alarm

#### Scenario: A query without the stack dimension fails rspec

- **WHEN** a burn-rate alarm query has no `Stack` dimension, or a `Stack` value other than the reference to `AWS::StackName`
- **THEN** the spec fails and names the alarm
