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

- **WHEN** the adapter is built with `GREETER_STACK_NAME` set to `greeter-http-dev` and records a metric
- **THEN** the emitted line has `Stack` `greeter-http-dev`, and the dimension sets are `[Service, Stack, Synthetic]` and `[Service, Stack, Synthetic, Outcome]`

#### Scenario: A missing stack name is reported as unknown

- **WHEN** the adapter is built with `GREETER_STACK_NAME` unset or empty and records a metric
- **THEN** the emitted line has `Stack` `unknown`

#### Scenario: Nothing else is written to stdout

- **WHEN** the adapter handles a request while the collector is unreachable
- **THEN** every line on stdout parses as JSON with `_aws.CloudWatchMetrics`, and the OpenTelemetry SDK logger writes nothing

## ADDED Requirements

### Requirement: The function is told its stack name

`infra/template.yaml` SHALL set the environment variable `GREETER_STACK_NAME` on
`GreeterFunction` to the reference to `AWS::StackName`, so each stack's metrics
carry that stack's name.

#### Scenario: Template sets the stack name

- **WHEN** the SAM template is parsed
- **THEN** `GreeterFunction` has the environment variable `GREETER_STACK_NAME` with the value `!Ref AWS::StackName`
