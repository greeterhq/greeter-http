# One import block per live resource of the environment (design.md D3): 33
# blocks, no for_each, every id built only from variables set in
# <environment>.tfvars. Adoption creates nothing and destroys nothing;
# bin/tf-plan-check enforces that on the real plan.

# --- kms-key -------------------------------------------------------------------

import {
  to = module.kms_key.aws_kms_key.this
  id = var.kms_key_id
}

# --- dynamodb-counter ----------------------------------------------------------

import {
  to = module.counter.aws_dynamodb_table.this
  id = var.table_name
}

# --- lambda-http-api -----------------------------------------------------------

import {
  to = module.api.aws_iam_role.this
  id = var.function_role_name
}

import {
  to = module.api.aws_iam_role_policy.data
  id = "${var.function_role_name}:${var.function_data_policy_name}"
}

import {
  to = module.api.aws_iam_role_policy.tracing
  id = "${var.function_role_name}:${var.function_tracing_policy_name}"
}

import {
  to = module.api.aws_iam_role_policy_attachment.managed["arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"]
  id = "${var.function_role_name}/${var.function_managed_policy_arns[0]}"
}

import {
  to = module.api.aws_iam_role_policy_attachment.managed["arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess"]
  id = "${var.function_role_name}/${var.function_managed_policy_arns[1]}"
}

import {
  to = module.api.aws_cloudwatch_log_group.function
  id = var.function_log_group_name
}

import {
  to = module.api.aws_lambda_function.this
  id = var.function_name
}

import {
  to = module.api.aws_cloudwatch_log_group.access
  id = var.access_log_group_name
}

import {
  to = module.api.aws_apigatewayv2_api.this
  id = var.api_id
}

import {
  to = module.api.aws_apigatewayv2_integration.this["POST /greetings"]
  id = "${var.api_id}/${var.integration_id}"
}

import {
  to = module.api.aws_apigatewayv2_route.this["POST /greetings"]
  id = "${var.api_id}/${var.route_id}"
}

import {
  to = module.api.aws_apigatewayv2_stage.default
  id = "${var.api_id}/${var.api_stage_name}"
}

import {
  to = module.api.aws_lambda_permission.api
  id = "${var.function_name}/${var.permission_statement_id}"
}

# --- observability -------------------------------------------------------------

import {
  to = module.observability.aws_sns_topic.paging
  id = var.topic_arn
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.http_5xx
  id = var.http_5xx_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.http_latency_p95
  id = var.http_latency_p95_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.fast_burn_long
  id = var.fast_burn_long_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.fast_burn_short
  id = var.fast_burn_short_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.slow_burn_long
  id = var.slow_burn_long_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.slow_burn_short
  id = var.slow_burn_short_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_metric_alarm.canary_success
  id = var.canary_success_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_composite_alarm.fast_burn_page
  id = var.fast_burn_page_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_composite_alarm.slow_burn_ticket
  id = var.slow_burn_ticket_alarm_name
}

import {
  to = module.observability.aws_cloudwatch_dashboard.slo
  id = var.dashboard_name
}

import {
  to = module.observability.aws_s3_bucket.artifacts
  id = var.canary_bucket_name
}

import {
  to = module.observability.aws_s3_bucket_server_side_encryption_configuration.artifacts
  id = var.canary_bucket_name
}

import {
  to = module.observability.aws_s3_bucket_public_access_block.artifacts
  id = var.canary_bucket_name
}

import {
  to = module.observability.aws_s3_bucket_lifecycle_configuration.artifacts
  id = var.canary_bucket_name
}

import {
  to = module.observability.aws_iam_role.canary
  id = var.canary_role_name
}

import {
  to = module.observability.aws_iam_role_policy.canary
  id = "${var.canary_role_name}:${var.canary_policy_name}"
}

import {
  to = module.observability.aws_synthetics_canary.health
  id = var.canary_name
}
