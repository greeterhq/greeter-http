# Requirement: Every module input reproduces the live value
# Scenario: Physical names match the inventory
#
# Run once per environment from infra/terraform/greeter-http:
#   terraform test -var-file=stage.tfvars -filter=tests/physical-names-match-the-inventory.tftest.hcl
#   terraform test -var-file=prod.tfvars  -filter=tests/physical-names-match-the-inventory.tftest.hcl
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

run "physical_names_match_the_inventory" {
  command = plan

  assert {
    condition     = var.region == split(":", jsondecode(file("../inventory/greeter-http-${var.environment}.json")).kms_key.Arn)[3]
    error_message = "region must be the inventory key's region."
  }

  assert {
    condition     = var.account_id == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).kms_key.AWSAccountId
    error_message = "account_id must be the inventory key's account."
  }

  assert {
    condition     = var.kms_key_id == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).kms_key.KeyId
    error_message = "kms_key_id must be the inventory key id."
  }

  assert {
    condition     = var.kms_key_description == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).kms_key.Description
    error_message = "kms_key_description must be the inventory key description."
  }

  assert {
    condition     = module.counter.table_name == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).table.TableName
    error_message = "The table name must be the inventory table name."
  }

  assert {
    condition     = module.api.function_name == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.FunctionName
    error_message = "The function name must be the inventory function name."
  }

  assert {
    condition     = module.api.role_name == reverse(split("/", jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.Role))[0]
    error_message = "The function role name must be the inventory function's role."
  }

  assert {
    condition     = strcontains(jsonencode(jsondecode(file("../inventory/greeter-http-${var.environment}.json")).roles[module.api.role_name].inline_policies[var.function_data_policy_name]), "dynamodb:PutItem")
    error_message = "function_data_policy_name must name the live inline policy that grants the DynamoDB actions."
  }

  assert {
    condition     = strcontains(jsonencode(jsondecode(file("../inventory/greeter-http-${var.environment}.json")).roles[module.api.role_name].inline_policies[var.function_tracing_policy_name]), "xray:PutTraceSegments")
    error_message = "function_tracing_policy_name must name the live inline policy that grants the X-Ray actions."
  }

  assert {
    condition     = var.api_name == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).api.Name
    error_message = "api_name must be the inventory API name."
  }

  assert {
    condition     = var.api_id == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).api.ApiId
    error_message = "api_id must be the inventory API id."
  }

  assert {
    condition     = var.integration_id == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).integrations[0].IntegrationId
    error_message = "integration_id must be the inventory integration id."
  }

  assert {
    condition     = var.route_id == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).routes[0].RouteId
    error_message = "route_id must be the inventory route id."
  }

  assert {
    condition     = module.api.function_log_group_name == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.LoggingConfig.LogGroup
    error_message = "The function log group must be the inventory function's log group."
  }

  assert {
    condition     = module.api.access_log_group_name == reverse(split(":log-group:", jsondecode(file("../inventory/greeter-http-${var.environment}.json")).stage.AccessLogSettings.DestinationArn))[0]
    error_message = "The access log group must be the inventory stage's access log destination."
  }

  assert {
    condition     = var.permission_statement_id == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function_policy.Statement[0].Sid
    error_message = "permission_statement_id must be the inventory permission's Sid."
  }

  assert {
    condition     = var.topic_arn == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).topic.TopicArn
    error_message = "topic_arn must be the inventory topic ARN."
  }

  assert {
    condition     = var.topic_name == reverse(split(":", jsondecode(file("../inventory/greeter-http-${var.environment}.json")).topic.TopicArn))[0]
    error_message = "topic_name must be the inventory topic's name."
  }

  assert {
    condition     = var.topic_display_name == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).topic.DisplayName
    error_message = "topic_display_name must be the inventory topic display name."
  }

  assert {
    condition = alltrue([
      for pair in [
        [module.observability.http_5xx_alarm_name, "Http5xxAlarm"],
        [module.observability.http_latency_p95_alarm_name, "HttpLatencyP95Alarm"],
        [module.observability.fast_burn_long_alarm_name, "FastBurn1hAlarm"],
        [module.observability.fast_burn_short_alarm_name, "FastBurn5mAlarm"],
        [module.observability.slow_burn_long_alarm_name, "SlowBurn6hAlarm"],
        [module.observability.slow_burn_short_alarm_name, "SlowBurn30mAlarm"],
        [module.observability.fast_burn_page_alarm_name, "FastBurnPageAlarm"],
        [module.observability.slow_burn_ticket_alarm_name, "SlowBurnTicketAlarm"],
        [module.observability.canary_success_alarm_name, "CanarySuccessAlarm"],
        [module.observability.dashboard_name, "SloDashboard"],
        [var.canary_bucket_name, "CanaryArtifactsBucket"],
        [var.canary_role_name, "CanaryRole"],
        [module.observability.canary_name, "HealthCanary"],
        ] : pair[0] == {
        for resource in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).resources :
        resource.LogicalResourceId => resource.PhysicalResourceId
      }[pair[1]]
    ])
    error_message = "Every alarm, dashboard, bucket, canary role and canary name must be the inventory's physical id."
  }

  assert {
    condition     = var.canary_role_name == reverse(split("/", jsondecode(file("../inventory/greeter-http-${var.environment}.json")).canary.ExecutionRoleArn))[0]
    error_message = "canary_role_name must be the inventory canary's execution role."
  }
}
