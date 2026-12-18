# Requirement: Each CD role's policy allows a Terraform deploy of its own environment and nothing more
# Scenario: A scopable action on Resource star fails the plan (T4)
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/a-scopable-action-on-resource-star-fails-the-plan-t4.tftest.hcl
#
# Each run points one CD policy variable at a fixture that allows
# lambda:UpdateFunctionCode on "*". The plan must fail on that variable's T4
# validation (design.md D4).
#
# Every import target needs an override_resource under the mock provider.

mock_provider "aws" {}

override_resource {
  target = module.cd_prod_role.aws_iam_role.this
  values = {
    id  = "greeter-http-cd-deploy"
    arn = "arn:aws:iam::757721680185:role/greeter-http-cd-deploy"
  }
}

override_resource {
  target = module.cd_prod_role.aws_iam_role_policy.this
}

override_resource {
  target = module.slo_report_role.aws_iam_role.this
  values = {
    id  = "greeter-http-slo-report"
    arn = "arn:aws:iam::757721680185:role/greeter-http-slo-report"
  }
}

override_resource {
  target = module.slo_report_role.aws_iam_role_policy.this
}

run "update_function_code_on_star_fails_the_prod_policy" {
  command = plan

  variables {
    cd_prod_policy_file = "tests/fixtures/t4-update-function-code-on-star.json"
  }

  expect_failures = [var.cd_prod_policy_file]
}

run "update_function_code_on_star_fails_the_stage_policy" {
  command = plan

  variables {
    cd_stage_policy_file = "tests/fixtures/t4-update-function-code-on-star.json"
  }

  expect_failures = [var.cd_stage_policy_file]
}
