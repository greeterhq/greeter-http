# One greeter-http environment, adopted from its deleted SAM stack. Every value
# comes from <environment>.tfvars, which records the live values in
# ../inventory/greeter-http-<environment>.json. Module outputs wire one module's
# ARNs and ids into the next (design.md D2).

module "kms_key" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/kms-key?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

  region      = var.region
  account_id  = var.account_id
  description = var.kms_key_description
}

module "counter" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/dynamodb-counter?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

  table_name                  = var.table_name
  ttl_attribute               = var.ttl_attribute
  deletion_protection_enabled = var.table_deletion_protection
}

module "api" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/lambda-http-api?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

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
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/observability?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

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

  dashboard_name   = var.dashboard_name
  bucket_name      = var.canary_bucket_name
  canary_role_name = var.canary_role_name
  canary_name      = var.canary_name

  schedule_expression      = var.canary_schedule
  runtime_version          = var.canary_runtime_version
  artifact_expiration_days = var.canary_artifact_expiration_days
}
