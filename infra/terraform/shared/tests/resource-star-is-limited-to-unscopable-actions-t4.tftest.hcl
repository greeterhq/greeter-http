# Requirement: Each CD role's policy allows a Terraform deploy of its own environment and nothing more
# Scenario: Resource star is limited to unscopable actions (T4)
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/resource-star-is-limited-to-unscopable-actions-t4.tftest.hcl
#
# Plans with both real CD policy files (the variable defaults). The plan must
# succeed, so every policy-file validation passes, and every statement whose
# Resource is "*" must hold only actions of the T4 list in design.md D4.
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

run "both_cd_policies_use_resource_star_only_for_t4_actions" {
  command = plan

  assert {
    condition     = var.cd_prod_policy_file == "policies/cd-deploy-prod.json" && var.cd_stage_policy_file == "policies/cd-deploy-stage.json"
    error_message = "The plan must use the real CD policy files."
  }

  assert {
    condition = alltrue([
      for statement in flatten([jsondecode(file(var.cd_prod_policy_file)).Statement]) :
      !contains(try(flatten([statement.Resource]), []), "*") ||
      alltrue([for action in flatten([statement.Action]) : contains(["logs:DescribeLogGroups"], action)])
    ])
    error_message = "cd-deploy-prod.json allows an action outside the T4 list on Resource \"*\"."
  }

  assert {
    condition = alltrue([
      for statement in flatten([jsondecode(file(var.cd_stage_policy_file)).Statement]) :
      !contains(try(flatten([statement.Resource]), []), "*") ||
      alltrue([for action in flatten([statement.Action]) : contains(["logs:DescribeLogGroups"], action)])
    ])
    error_message = "cd-deploy-stage.json allows an action outside the T4 list on Resource \"*\"."
  }
}
