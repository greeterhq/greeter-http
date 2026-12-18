# Requirement: Every module input reproduces the live value
# Scenario: Tags match the inventory
#
# Run once per environment from infra/terraform/greeter-http:
#   terraform test -var-file=stage.tfvars -filter=tests/tags-match-the-inventory.tftest.hcl
#   terraform test -var-file=prod.tfvars  -filter=tests/tags-match-the-inventory.tftest.hcl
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

run "tags_match_the_inventory" {
  command = plan

  assert {
    condition = var.function_tags == tomap({ "lambda:createdBy" = "SAM" }) && var.function_tags == tomap({
      for key, value in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function_tags :
      key => value if !startswith(key, "aws:")
    })
    error_message = "function_tags must be lambda:createdBy = SAM, the function's tags without aws: keys."
  }

  assert {
    condition = var.function_tags == tomap({
      for tag in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).roles[module.api.role_name].role.Tags :
      tag.Key => tag.Value if !startswith(tag.Key, "aws:")
    })
    error_message = "function_tags must also be the function role's tags without aws: keys."
  }

  assert {
    condition = var.api_tags == tomap({ "httpapi:createdBy" = "SAM" }) && var.api_tags == tomap({
      for key, value in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).api.Tags :
      key => value if !startswith(key, "aws:")
    })
    error_message = "api_tags must be httpapi:createdBy = SAM, the API's tags without aws: keys."
  }

  assert {
    condition = var.api_tags == tomap({
      for key, value in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).stage.Tags :
      key => value if !startswith(key, "aws:")
    })
    error_message = "api_tags must also be the stage's tags without aws: keys."
  }

  # The shared tags are empty: every other tagged resource carries only aws: tags.
  assert {
    condition = alltrue(concat(
      [for group in values(jsondecode(file("../inventory/greeter-http-${var.environment}.json")).log_groups) : alltrue([for key in keys(group.tags) : startswith(key, "aws:")])],
      [for tag in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).kms_tags : startswith(tag.TagKey, "aws:")],
      [for tag in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).table_tags : startswith(tag.Key, "aws:")],
      [for tag in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).topic_tags : startswith(tag.Key, "aws:")],
      [for tag in jsondecode(file("../inventory/greeter-http-${var.environment}.json")).bucket.tagging.TagSet : startswith(tag.Key, "aws:")],
      flatten([for tags in values(jsondecode(file("../inventory/greeter-http-${var.environment}.json")).alarm_tags) : [for tag in tags : startswith(tag.Key, "aws:")]]),
    ))
    error_message = "The inventory has a non-aws: tag on a resource that takes only the shared tags, so the shared tags cannot be empty."
  }
}
