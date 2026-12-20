# Spec Delta

## REMOVED Requirements

### Requirement: Burn-rate alarms measure the error ratio on the EMF metrics

**Reason**: greeter-infra-modules v0.1.0 and its tests own the burn-rate
alarms. The `observability` module defines the four window alarms, and
`modules/observability/tests/burn-rate-alarms-page-through-composite-alarms.tftest.hcl`
checks their queries, `Stack` dimension, expression, thresholds, periods,
evaluation periods and missing-data treatment (runs
`window_alarms_read_the_request_metric_of_this_stack` and
`default_windows_and_thresholds_match_the_template`). The alarms in
`infra/template.yaml` deploy nothing.

**Migration**: The thresholds and periods the root passes to the module are
checked against `docs/slos.yaml` by slo-definitions "The root's SLO alarm
inputs match docs/slos.yaml". The examples of
`spec/slo/template_alerting_spec.rb` are deleted with that file.

### Requirement: Window pairs are combined with AND into composite alarms

**Reason**: greeter-infra-modules v0.1.0 and its tests own the composite
alarms. The `observability` module defines both, and
`modules/observability/tests/burn-rate-alarms-page-through-composite-alarms.tftest.hcl`
checks their rules, descriptions and paging-topic actions, and that the window
alarms have no actions (runs `window_alarms_have_no_actions` and
`composite_alarms_combine_each_pair_and_notify_the_paging_topic`). The
composite alarms in `infra/template.yaml` deploy nothing.

**Migration**: None in this repo. The examples of
`spec/slo/template_alerting_spec.rb` are deleted with that file.

### Requirement: The latency SLO keeps HttpLatencyP95Alarm

**Reason**: greeter-infra-modules v0.1.0 and its tests own the latency alarm.
The `observability` module defines it, and
`modules/observability/tests/api-alarms-notify-the-paging-topic.tftest.hcl`
checks its metric, statistic, threshold and paging-topic actions (runs
`the_latency_alarm_matches_the_template` and
`both_alarms_notify_the_paging_topic_on_alarm_and_ok`). The template parameter
this requirement guarded against exists only in `infra/template.yaml`, which
deploys nothing.

**Migration**: The `latency_p95_threshold_ms` the root passes is checked
against `docs/slos.yaml` by slo-definitions "The root's SLO alarm inputs match
docs/slos.yaml". The examples of `spec/slo/template_alerting_spec.rb` are
deleted with that file.

### Requirement: A dashboard shows the SLI, the error budget and the burn rate

**Reason**: greeter-infra-modules v0.1.0 and its tests own the SLO dashboard.
The `observability` module defines it, and
`modules/observability/tests/slo-dashboard-shows-the-four-slo-widgets.tftest.hcl`
checks its name, its four widgets and that the error budget and latency
objective come from the module inputs (runs
`the_dashboard_is_named_after_the_stack`,
`the_dashboard_body_matches_the_template` and
`error_budget_and_latency_objective_come_from_inputs`). The dashboard in
`infra/template.yaml` deploys nothing.

**Migration**: The `error_budget` and `latency_p95_threshold_ms` the root
passes are checked against `docs/slos.yaml` by slo-definitions "The root's SLO
alarm inputs match docs/slos.yaml". The examples of
`spec/slo/template_alerting_spec.rb` are deleted with that file.
