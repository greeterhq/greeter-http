# One greeter-http environment, adopted from its deleted SAM stack. Every value
# comes from <environment>.tfvars, which records the live values in
# ../inventory/greeter-http-<environment>.json, except the SLO inputs of the
# observability module, which come from docs/slos.yaml (locals below). Module
# outputs wire one module's ARNs and ids into the next (design.md D2).

# The SLO alarm inputs, read from docs/slos.yaml at the same commit as this root
# (retire-template-requirements design.md D2 and D3). SLOs and alarms are looked
# up by name. The error budget is rounded to six decimal places, because
# 1 - 0.999 is not exactly 0.001 in Terraform; six places cover objectives up
# to 99.9999%. Each period is the window in minutes times 60. Every value equals
# the module default, so the alarms do not change; the root's Terraform tests
# check both.
locals {
  slos       = { for slo in yamldecode(file("${path.module}/../../../docs/slos.yaml")).slos : slo.name => slo }
  slo_alarms = { for alarm in local.slos.availability.alarms : alarm.name => alarm }

  slo_alarm_inputs = {
    error_budget             = tonumber(format("%.6f", 1 - local.slos.availability.objective))
    fast_burn_rate           = local.slo_alarms["fast-burn"].burn_rate
    slow_burn_rate           = local.slo_alarms["slow-burn"].burn_rate
    fast_burn_long_period    = local.slo_alarms["fast-burn"].long_window_minutes * 60
    fast_burn_short_period   = local.slo_alarms["fast-burn"].short_window_minutes * 60
    slow_burn_long_period    = local.slo_alarms["slow-burn"].long_window_minutes * 60
    slow_burn_short_period   = local.slo_alarms["slow-burn"].short_window_minutes * 60
    latency_p95_threshold_ms = local.slos.latency_p95.alarm.threshold_ms
  }
}

# The one place that names the greeter-infra-modules version. Every module
# source below ends in ?ref=${local.module_ref}.
locals {
  module_ref = "6377b585b18405b632073899bdedde424a66c958" # v0.2.0
}

module "kms_key" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/kms-key?ref=${local.module_ref}"

  region      = var.region
  account_id  = var.account_id
  description = var.kms_key_description
}

module "counter" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/dynamodb-counter?ref=${local.module_ref}"

  table_name                  = var.table_name
  ttl_attribute               = var.ttl_attribute
  deletion_protection_enabled = var.table_deletion_protection
}

module "api" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/lambda-http-api?ref=${local.module_ref}"

  region     = var.region
  account_id = var.account_id

  function_name         = var.function_name
  role_name             = var.function_role_name
  data_policy_name      = var.function_data_policy_name
  tracing_policy_name   = var.function_tracing_policy_name
  api_name              = var.api_name
  access_log_group_name = var.access_log_group_name
  statement_id          = var.permission_statement_id

  handler     = var.handler
  runtime     = var.runtime
  timeout     = var.function_timeout
  memory_size = var.function_memory_size
  layers      = var.function_layers

  environment_variables = var.function_environment

  filename         = var.lambda_zip
  source_code_hash = filebase64sha256(var.lambda_zip)

  kms_key_arn         = module.kms_key.key_arn
  table_arn           = module.counter.table_arn
  managed_policy_arns = var.function_managed_policy_arns

  retention_in_days = var.log_retention_days
  routes            = var.routes
  throttle_burst    = var.throttle_burst
  throttle_rate     = var.throttle_rate
  access_log_format = var.access_log_format

  function_tags = var.function_tags
  api_tags      = var.api_tags
}

module "observability" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/observability?ref=${local.module_ref}"

  region     = var.region
  account_id = var.account_id
  stack_name = var.stack_name

  kms_key_arn  = module.kms_key.key_arn
  api_id       = module.api.api_id
  api_endpoint = module.api.api_endpoint

  topic_name         = var.topic_name
  topic_display_name = var.topic_display_name
  alarm_email        = var.alarm_email

  http_5xx_alarm_name         = var.http_5xx_alarm_name
  http_latency_p95_alarm_name = var.http_latency_p95_alarm_name
  fast_burn_long_alarm_name   = var.fast_burn_long_alarm_name
  fast_burn_short_alarm_name  = var.fast_burn_short_alarm_name
  slow_burn_long_alarm_name   = var.slow_burn_long_alarm_name
  slow_burn_short_alarm_name  = var.slow_burn_short_alarm_name
  fast_burn_page_alarm_name   = var.fast_burn_page_alarm_name
  slow_burn_ticket_alarm_name = var.slow_burn_ticket_alarm_name
  canary_success_alarm_name   = var.canary_success_alarm_name

  error_budget             = local.slo_alarm_inputs.error_budget
  fast_burn_rate           = local.slo_alarm_inputs.fast_burn_rate
  slow_burn_rate           = local.slo_alarm_inputs.slow_burn_rate
  fast_burn_long_period    = local.slo_alarm_inputs.fast_burn_long_period
  fast_burn_short_period   = local.slo_alarm_inputs.fast_burn_short_period
  slow_burn_long_period    = local.slo_alarm_inputs.slow_burn_long_period
  slow_burn_short_period   = local.slo_alarm_inputs.slow_burn_short_period
  latency_p95_threshold_ms = local.slo_alarm_inputs.latency_p95_threshold_ms

  dashboard_name   = var.dashboard_name
  bucket_name      = var.canary_bucket_name
  canary_role_name = var.canary_role_name
  canary_name      = var.canary_name

  schedule_expression      = var.canary_schedule
  runtime_version          = var.canary_runtime_version
  artifact_expiration_days = var.canary_artifact_expiration_days
}
