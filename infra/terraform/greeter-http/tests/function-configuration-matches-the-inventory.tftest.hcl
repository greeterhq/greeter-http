# Requirement: Every module input reproduces the live value
# Scenario: Function configuration matches the inventory
#
# Run once per environment from infra/terraform/greeter-http:
#   terraform test -var-file=stage.tfvars -filter=tests/function-configuration-matches-the-inventory.tftest.hcl
#   terraform test -var-file=prod.tfvars  -filter=tests/function-configuration-matches-the-inventory.tftest.hcl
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

run "function_configuration_matches_the_inventory" {
  command = plan

  assert {
    condition     = var.handler == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.Handler
    error_message = "handler must be the inventory function handler."
  }

  assert {
    condition     = var.runtime == "ruby3.3" && var.runtime == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.Runtime
    error_message = "runtime must be ruby3.3, the inventory function runtime."
  }

  assert {
    condition     = var.environment == "stage" ? var.function_memory_size == 512 : (var.function_memory_size == 256 && var.function_memory_size == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.MemorySize)
    error_message = "function_memory_size must be 512 in stage, and 256, the inventory function memory, in prod."
  }

  assert {
    condition     = var.function_timeout == 10 && var.function_timeout == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.Timeout
    error_message = "function_timeout must be 10, the inventory function timeout."
  }

  assert {
    condition     = var.function_layers == tolist([for layer in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.Layers : layer.Arn])
    error_message = "function_layers must be the inventory function's layer ARNs, in order."
  }

  assert {
    condition     = length(var.function_environment) == 7 && var.function_environment == tomap(jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.Environment.Variables)
    error_message = "function_environment must be the seven inventory environment variables."
  }

  assert {
    condition     = sort(var.function_managed_policy_arns) == sort([for policy in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).roles[module.api.role_name].attached_policies : policy.PolicyArn])
    error_message = "function_managed_policy_arns must be the managed policies attached to the live function role."
  }
}
