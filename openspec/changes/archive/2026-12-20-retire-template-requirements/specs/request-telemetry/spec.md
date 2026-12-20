# Spec Delta

## MODIFIED Requirements

### Requirement: The collector listens on localhost only

The ADOT collector configuration SHALL bind its OTLP receiver to `localhost:4318`
and SHALL export traces only to the regional X-Ray OTLP endpoint with SigV4
authentication. `infra/terraform/greeter-http` SHALL give the function the ADOT
collector layer and point it at that configuration and that receiver.

#### Scenario: Collector configuration

- **WHEN** `collector.yaml` is parsed
- **THEN** the OTLP http receiver endpoint is `localhost:4318`, no receiver endpoint contains `0.0.0.0` or an empty host, `traces_endpoint` is `https://xray.${env:AWS_REGION}.amazonaws.com/v1/traces`, and the exporter authenticator is `sigv4auth`

#### Scenario: The root points the function at the collector

- **WHEN** `stage.tfvars` and `prod.tfvars` are each planned under the mock provider
- **THEN** `function_layers` is exactly `arn:aws:lambda:eu-west-2:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4`, and `function_environment` has `OPENTELEMETRY_COLLECTOR_CONFIG_URI` = `/var/task/collector.yaml`, `OTEL_SERVICE_NAME` = `greeter-http` and `OTEL_EXPORTER_OTLP_ENDPOINT` = `http://localhost:4318`

## ADDED Requirements

### Requirement: The root tells the function its stack name

`infra/terraform/greeter-http` SHALL set the function environment variable
`GREETER_STACK_NAME` to the root's `stack_name`, `greeter-http-<environment>`,
so each environment's metrics carry that name. It is the value the deleted
stack set, as recorded in the environment's inventory.

#### Scenario: The root sets the stack name

- **WHEN** `stage.tfvars` and `prod.tfvars` are each planned under the mock provider
- **THEN** `function_environment["GREETER_STACK_NAME"]` equals `stack_name`, equals `greeter-http-<environment>`, and equals `GREETER_STACK_NAME` of the function in `infra/terraform/inventory/greeter-http-<environment>.json`

## REMOVED Requirements

### Requirement: The function is told its stack name

**Reason**: Replaced by the ADDED requirement in this change, "The root tells
the function its stack name". The function's environment is set by
`infra/terraform/greeter-http`; the `!Ref AWS::StackName` in
`infra/template.yaml` deploys nothing.

**Migration**: A Terraform test of the root checks `GREETER_STACK_NAME`.
`spec/infra/template_stack_spec.rb` is deleted.

### Requirement: The function role gains only the X-Ray write statement

**Reason**: greeter-infra-modules v0.1.0 and its tests own the function role.
The `lambda-http-api` module builds the role, its data policy and its tracing
policy, and its test
`modules/lambda-http-api/tests/execution-role-with-least-privilege-policies.tftest.hcl`
checks them (run `tracing_policy_allows_only_the_three_x_ray_write_actions`
for the three X-Ray actions on `*`). This repo no longer builds the role from
`infra/template.yaml`, which deploys nothing, and `bin/iam-check` read only
that template.

**Migration**: The root passes the live role's policy names and managed
policy ARNs from the inventory, checked by terraform-stack "Every module input
reproduces the live value". `bin/iam-check`, its CI step and
`spec/bin/iam_check_spec.rb` are deleted, and the X-Ray examples of
`spec/infra/template_telemetry_spec.rb` go with that file.
