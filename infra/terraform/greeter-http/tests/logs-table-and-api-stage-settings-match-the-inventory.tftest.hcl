# Requirement: Every module input reproduces the live value
# Scenario: Logs, table and API stage settings match the inventory
#
# Run once per environment from infra/terraform/greeter-http:
#   terraform test -var-file=stage.tfvars -filter=tests/logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl
#   terraform test -var-file=prod.tfvars  -filter=tests/logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl
#
# Every import target needs an override_resource under the mock provider
# (design.md D4). The values are the computed attributes the modules read.

mock_provider "aws" {}
mock_provider "archive" {}

variables {
  lambda_zip  = "tests/fixtures/lambda-package.txt"
  release_tag = "v0.5.33"
  root_ref    = "0123456789abcdef0123456789abcdef01234567"
}

override_resource {
  target = module.kms_key.aws_kms_key.this
  values = {
    arn    = "arn:aws:kms:eu-west-2:757721680185:key/00000000-0000-4000-8000-000000000000"
    key_id = "00000000-0000-4000-8000-000000000000"
  }
}

override_resource {
  target = module.counter.aws_dynamodb_table.this
  values = {
    arn = "arn:aws:dynamodb:eu-west-2:757721680185:table/greeter-http-test-GreetingsTable"
  }
}

override_resource {
  target = module.api.aws_iam_role.this
  values = {
    arn = "arn:aws:iam::757721680185:role/greeter-http-test-GreeterFunctionRole"
  }
}

override_resource {
  target = module.api.aws_iam_role_policy.data
}

override_resource {
  target = module.api.aws_iam_role_policy.tracing
}

override_resource {
  target = module.api.aws_iam_role_policy_attachment.managed
}

override_resource {
  target = module.api.aws_cloudwatch_log_group.function
  values = {
    arn = "arn:aws:logs:eu-west-2:757721680185:log-group:/aws/lambda/greeter-http-test-GreeterFunction"
  }
}

override_resource {
  target = module.api.aws_lambda_function.this
  values = {
    arn        = "arn:aws:lambda:eu-west-2:757721680185:function:greeter-http-test-GreeterFunction"
    invoke_arn = "arn:aws:apigateway:eu-west-2:lambda:path/2015-03-31/functions/arn:aws:lambda:eu-west-2:757721680185:function:greeter-http-test-GreeterFunction/invocations"
  }
}

override_resource {
  target = module.api.aws_cloudwatch_log_group.access
  values = {
    arn = "arn:aws:logs:eu-west-2:757721680185:log-group:/aws/apigateway/greeter-http-test-access"
  }
}

override_resource {
  target = module.api.aws_apigatewayv2_api.this
  values = {
    id            = "abcdefghij"
    api_endpoint  = "https://abcdefghij.execute-api.eu-west-2.amazonaws.com"
    execution_arn = "arn:aws:execute-api:eu-west-2:757721680185:abcdefghij"
  }
}

override_resource {
  target = module.api.aws_apigatewayv2_integration.this
  values = {
    id = "abc1234"
  }
}

override_resource {
  target = module.api.aws_apigatewayv2_route.this
}

override_resource {
  target = module.api.aws_apigatewayv2_stage.default
}

override_resource {
  target = module.api.aws_lambda_permission.api
}

override_resource {
  target = module.observability.aws_sns_topic.paging
  values = {
    arn = "arn:aws:sns:eu-west-2:757721680185:greeter-http-test-PagingTopic"
  }
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.http_5xx
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.http_latency_p95
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.fast_burn_long
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.fast_burn_short
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.slow_burn_long
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.slow_burn_short
}

override_resource {
  target = module.observability.aws_cloudwatch_metric_alarm.canary_success
}

override_resource {
  target = module.observability.aws_cloudwatch_composite_alarm.fast_burn_page
}

override_resource {
  target = module.observability.aws_cloudwatch_composite_alarm.slow_burn_ticket
}

override_resource {
  target = module.observability.aws_cloudwatch_dashboard.slo
}

override_resource {
  target = module.observability.aws_s3_bucket.artifacts
  values = {
    id  = "greeter-http-test-canaryartifactsbucket"
    arn = "arn:aws:s3:::greeter-http-test-canaryartifactsbucket"
  }
}

override_resource {
  target = module.observability.aws_s3_bucket_server_side_encryption_configuration.artifacts
}

override_resource {
  target = module.observability.aws_s3_bucket_public_access_block.artifacts
}

override_resource {
  target = module.observability.aws_s3_bucket_lifecycle_configuration.artifacts
}

override_resource {
  target = module.observability.aws_iam_role.canary
  values = {
    arn = "arn:aws:iam::757721680185:role/greeter-http-test-CanaryRole"
  }
}

override_resource {
  target = module.observability.aws_iam_role_policy.canary
}

override_resource {
  target = module.observability.aws_synthetics_canary.health
}

run "logs_table_and_api_stage_settings_match_the_inventory" {
  command = plan

  assert {
    condition = var.log_retention_days == 14 && alltrue([
      for group in values(jsondecode(file("../inventory/greeter-http-${var.environment}.json")).log_groups) :
      group.group.retentionInDays == var.log_retention_days
    ])
    error_message = "log_retention_days must be 14, the retention of both inventory log groups."
  }

  assert {
    # detect-drift design.md D6: deletion protection is the one input that is
    # not the inventory value. The user turns it on with update-table, and the
    # inventory stays the adoption snapshot (false), so it is not compared.
    condition     = var.table_deletion_protection == true
    error_message = "table_deletion_protection must be true: detect-drift turns deletion protection on (design.md D6), and the inventory is the adoption snapshot."
  }

  assert {
    condition     = var.ttl_attribute == "expires_at" && var.ttl_attribute == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).table_ttl.TimeToLiveDescription.AttributeName
    error_message = "ttl_attribute must be expires_at, the inventory table's TTL attribute."
  }

  assert {
    condition     = var.throttle_burst == 50 && var.throttle_burst == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).stage.DefaultRouteSettings.ThrottlingBurstLimit
    error_message = "throttle_burst must be 50, the inventory stage burst limit."
  }

  assert {
    condition     = var.throttle_rate == 25 && var.throttle_rate == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).stage.DefaultRouteSettings.ThrottlingRateLimit
    error_message = "throttle_rate must be 25, the inventory stage rate limit."
  }

  assert {
    condition     = var.access_log_format == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).stage.AccessLogSettings.Format
    error_message = "access_log_format must be the inventory stage's access log format."
  }

  assert {
    condition     = var.routes == tolist([for route in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).routes : route.RouteKey])
    error_message = "routes must be the inventory route keys."
  }

  # The canary's settings, which the design's input table also checks by test.
  assert {
    condition     = var.canary_schedule == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).canary.Schedule.Expression
    error_message = "canary_schedule must be the inventory canary schedule."
  }

  assert {
    condition     = var.canary_runtime_version == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).canary.RuntimeVersion
    error_message = "canary_runtime_version must be the inventory canary runtime."
  }

  assert {
    condition     = var.canary_artifact_expiration_days == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).bucket.lifecycle.Rules[0].Expiration.Days
    error_message = "canary_artifact_expiration_days must be the inventory bucket's expiration."
  }
}
