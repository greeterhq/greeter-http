# Requirement: Each CD role's policy allows a Terraform deploy of its own environment and nothing more
# Scenario: A broad or unconditioned PassRole fails the plan (T5)
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/a-broad-or-unconditioned-passrole-fails-the-plan-t5.tftest.hcl
#
# Each run points one CD policy variable at a fixture whose only statement
# allows iam:PassRole on role/greeter-http-*, on the other environment's
# function role, on its own canary role, or on its own function role without
# the iam:PassedToService condition. The plan must fail on that variable's T5
# validation (design.md D4, S7). The role ARNs come from the inventories.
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

# --- prod policy ---------------------------------------------------------------

run "prod_passrole_on_a_role_wildcard_fails" {
  command = plan

  variables {
    cd_prod_policy_file = "tests/fixtures/t5-passrole-role-wildcard.json"
  }

  expect_failures = [var.cd_prod_policy_file]
}

run "prod_passrole_on_the_stage_function_role_fails" {
  command = plan

  variables {
    cd_prod_policy_file = "tests/fixtures/t5-passrole-stage-function-role.json"
  }

  expect_failures = [var.cd_prod_policy_file]
}

run "prod_passrole_on_the_prod_canary_role_fails" {
  command = plan

  variables {
    cd_prod_policy_file = "tests/fixtures/t5-passrole-prod-canary-role.json"
  }

  expect_failures = [var.cd_prod_policy_file]
}

run "prod_passrole_without_the_passed_to_service_condition_fails" {
  command = plan

  variables {
    cd_prod_policy_file = "tests/fixtures/t5-passrole-prod-function-role-no-condition.json"
  }

  expect_failures = [var.cd_prod_policy_file]
}

# --- stage policy --------------------------------------------------------------

run "stage_passrole_on_a_role_wildcard_fails" {
  command = plan

  variables {
    cd_stage_policy_file = "tests/fixtures/t5-passrole-role-wildcard.json"
  }

  expect_failures = [var.cd_stage_policy_file]
}

run "stage_passrole_on_the_prod_function_role_fails" {
  command = plan

  variables {
    cd_stage_policy_file = "tests/fixtures/t5-passrole-prod-function-role.json"
  }

  expect_failures = [var.cd_stage_policy_file]
}

run "stage_passrole_on_the_stage_canary_role_fails" {
  command = plan

  variables {
    cd_stage_policy_file = "tests/fixtures/t5-passrole-stage-canary-role.json"
  }

  expect_failures = [var.cd_stage_policy_file]
}

run "stage_passrole_without_the_passed_to_service_condition_fails" {
  command = plan

  variables {
    cd_stage_policy_file = "tests/fixtures/t5-passrole-stage-function-role-no-condition.json"
  }

  expect_failures = [var.cd_stage_policy_file]
}
