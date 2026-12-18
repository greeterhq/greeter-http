# Requirement: The Terraform root composes the four modules for one environment
# Scenario: Each tfvars file selects one environment
#
# Run once per environment from infra/terraform/greeter-http:
#   terraform test -var-file=stage.tfvars -filter=tests/each-tfvars-file-selects-one-environment.tftest.hcl
#   terraform test -var-file=prod.tfvars  -filter=tests/each-tfvars-file-selects-one-environment.tftest.hcl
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

run "the_tfvars_file_selects_one_environment" {
  command = plan

  assert {
    condition     = contains(["stage", "prod"], var.environment)
    error_message = "environment must be stage or prod."
  }

  assert {
    condition     = var.stack_name == "greeter-http-${var.environment}"
    error_message = "stack_name must be greeter-http-<environment>."
  }

  assert {
    condition     = jsondecode(file("../inventory/greeter-http-${var.environment}.json")).stack == var.stack_name
    error_message = "stack_name must be the inventory's stack."
  }

  assert {
    condition = alltrue([
      for name in [
        module.counter.table_name,
        module.api.function_name,
        module.api.role_name,
        module.api.function_log_group_name,
        module.api.access_log_group_name,
        module.observability.canary_name,
        module.observability.dashboard_name,
        module.observability.http_5xx_alarm_name,
        module.observability.http_latency_p95_alarm_name,
        module.observability.fast_burn_long_alarm_name,
        module.observability.fast_burn_short_alarm_name,
        module.observability.slow_burn_long_alarm_name,
        module.observability.slow_burn_short_alarm_name,
        module.observability.fast_burn_page_alarm_name,
        module.observability.slow_burn_ticket_alarm_name,
        module.observability.canary_success_alarm_name,
      ] : strcontains(name, "greeter-http-${var.environment}")
    ])
    error_message = "Every module name output must contain greeter-http-<environment>."
  }

  assert {
    condition = alltrue([
      for name in [
        module.counter.table_name,
        module.api.function_name,
        module.api.role_name,
        module.api.function_log_group_name,
        module.api.access_log_group_name,
        module.observability.canary_name,
        module.observability.dashboard_name,
        module.observability.http_5xx_alarm_name,
        module.observability.http_latency_p95_alarm_name,
        module.observability.fast_burn_long_alarm_name,
        module.observability.fast_burn_short_alarm_name,
        module.observability.slow_burn_long_alarm_name,
        module.observability.slow_burn_short_alarm_name,
        module.observability.fast_burn_page_alarm_name,
        module.observability.slow_burn_ticket_alarm_name,
        module.observability.canary_success_alarm_name,
      ] : !strcontains(name, var.environment == "stage" ? "greeter-http-prod" : "greeter-http-stage")
    ])
    error_message = "No module name output may contain the other environment's name."
  }
}
