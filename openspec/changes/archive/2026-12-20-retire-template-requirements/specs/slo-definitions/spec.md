# Spec Delta

## ADDED Requirements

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

## REMOVED Requirements

### Requirement: The template's alarm thresholds match docs/slos.yaml

**Reason**: Replaced by the ADDED requirement in this change, "The root's SLO
alarm inputs match docs/slos.yaml". The alarms are deployed by
`infra/terraform/greeter-http` through the greeter-infra-modules v0.1.0
`observability` module; the literals in `infra/template.yaml` deploy nothing.

**Migration**: The root reads `docs/slos.yaml` and passes the SLO inputs to
the module, and a Terraform test of the root checks them.
`spec/slo/template_slo_check_spec.rb`, `spec/support/slo_check.rb` and the
template fixtures in `spec/fixtures/slo/` are deleted.
