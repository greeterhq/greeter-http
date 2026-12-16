## MODIFIED Requirements

### Requirement: Burn-rate alarms measure the error ratio on the EMF metrics

`infra/template.yaml` SHALL define four metric-math alarms, one per window. Each
computes the error ratio of this stack's non-synthetic `Requests` (server errors
over all) in the namespace `greeterHQ/greeter-http`, and alarms when the ratio is
greater than the burn rate times `0.001`. A window with no requests SHALL give an
error ratio of 0 and SHALL NOT alarm.

#### Scenario: Fast-burn alarms

- **WHEN** the template is parsed
- **THEN** the 1h alarm has period `3600` and the 5m alarm has period `300`, each with threshold `0.0144`, `GreaterThanThreshold`, one evaluation period and one datapoint to alarm

#### Scenario: Slow-burn alarms

- **WHEN** the template is parsed
- **THEN** the 6h alarm has period `21600` and the 30m alarm has period `1800`, each with threshold `0.006`, `GreaterThanThreshold`, one evaluation period and one datapoint to alarm

#### Scenario: Error ratio is computed from the two dimension sets

- **WHEN** an alarm's metrics are read
- **THEN** the errors query has the dimensions `Service=greeter-http`, `Stack` set to the reference to `AWS::StackName`, `Synthetic=false` and `Outcome=server_error`, the total query has `Service=greeter-http`, the same `Stack` and `Synthetic=false` only, and the expression divides the first by the second

#### Scenario: Another stack's requests do not move the alarm

- **WHEN** the alarms of the stack `greeter-http-stage` are read
- **THEN** no query of theirs omits the `Stack` dimension, so requests recorded with `Stack=greeter-http-prod` are outside their ratio

#### Scenario: No traffic does not alarm

- **WHEN** an alarm's expression is read, and its window has no `Requests` datapoints
- **THEN** the expression yields 0 (it fills a missing error count with 0 and returns 0 for a zero total) and `TreatMissingData` is `notBreaching`

### Requirement: A dashboard shows the SLI, the error budget and the burn rate

The template SHALL define an `AWS::CloudWatch::Dashboard` with
`DashboardName: !Sub ${AWS::StackName}-slo` and widgets for the 28-day
availability SLI, the error budget remaining over 28 days, the 1h and 6h burn
rates, and the API Gateway p95 latency against the objective. Every availability
widget SHALL filter on `Stack` = the stack's own name.

#### Scenario: Dashboard has the widgets

- **WHEN** the dashboard body is parsed
- **THEN** it has widgets titled `Availability SLI (28d)`, `Error budget remaining (28d)`, `Burn rate` and `Latency p95`

#### Scenario: Dashboard is named after the stack

- **WHEN** the template is parsed
- **THEN** the dashboard's `DashboardName` is `!Sub ${AWS::StackName}-slo`, which is `greeter-http-stage-slo` and `greeter-http-prod-slo` for the two stacks

#### Scenario: Dashboard uses the SLO's budget, metrics and stack

- **WHEN** the dashboard body is read
- **THEN** the SLI and burn-rate widgets use the same namespace and dimension sets as the alarms, including `Stack` set to the stack name, and the error budget is `0.001`, one minus the objective in `docs/slos.yaml`
