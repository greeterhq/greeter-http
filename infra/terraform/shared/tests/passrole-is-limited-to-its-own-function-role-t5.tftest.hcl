# Requirement: Each CD role's policy allows a Terraform deploy of its own environment and nothing more
# Scenario: PassRole is limited to its own function role (T5)
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/passrole-is-limited-to-its-own-function-role-t5.tftest.hcl
#
# Plans with both real CD policy files (the variable defaults). In each, the
# one statement with iam:PassRole names exactly its own environment's function
# role, with StringEquals iam:PassedToService lambda.amazonaws.com, and no
# canary role (design.md D4, S7).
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

run "each_cd_policy_passes_only_its_own_function_role" {
  command = plan

  assert {
    condition     = var.cd_prod_policy_file == "policies/cd-deploy-prod.json" && var.cd_stage_policy_file == "policies/cd-deploy-stage.json"
    error_message = "The plan must use the real CD policy files."
  }

  assert {
    condition     = var.cd_prod_function_role_arn == jsondecode(file("../inventory/greeter-http-prod.json")).function.Role
    error_message = "cd_prod_function_role_arn must be the prod function role in the inventory."
  }

  assert {
    condition     = var.cd_stage_function_role_arn == jsondecode(file("../inventory/greeter-http-stage.json")).function.Role
    error_message = "cd_stage_function_role_arn must be the stage function role in the inventory."
  }

  assert {
    condition = length([
      for statement in flatten([jsondecode(file(var.cd_prod_policy_file)).Statement]) : statement
      if contains(flatten([try(statement.Action, [])]), "iam:PassRole")
    ]) == 1
    error_message = "cd-deploy-prod.json must have exactly one statement with iam:PassRole."
  }

  assert {
    condition = alltrue([
      for statement in flatten([jsondecode(file(var.cd_prod_policy_file)).Statement]) :
      !contains(flatten([try(statement.Action, [])]), "iam:PassRole") || (
        length(flatten([statement.Resource])) == 1 &&
        one(flatten([statement.Resource])) == var.cd_prod_function_role_arn &&
        try(statement.Condition.StringEquals["iam:PassedToService"], "") == "lambda.amazonaws.com"
      )
    ])
    error_message = "cd-deploy-prod.json must pass only the prod function role, only to lambda.amazonaws.com."
  }

  assert {
    condition = length([
      for statement in flatten([jsondecode(file(var.cd_stage_policy_file)).Statement]) : statement
      if contains(flatten([try(statement.Action, [])]), "iam:PassRole")
    ]) == 1
    error_message = "cd-deploy-stage.json must have exactly one statement with iam:PassRole."
  }

  assert {
    condition = alltrue([
      for statement in flatten([jsondecode(file(var.cd_stage_policy_file)).Statement]) :
      !contains(flatten([try(statement.Action, [])]), "iam:PassRole") || (
        length(flatten([statement.Resource])) == 1 &&
        one(flatten([statement.Resource])) == var.cd_stage_function_role_arn &&
        try(statement.Condition.StringEquals["iam:PassedToService"], "") == "lambda.amazonaws.com"
      )
    ])
    error_message = "cd-deploy-stage.json must pass only the stage function role, only to lambda.amazonaws.com."
  }

  assert {
    condition = !anytrue([
      for file_name in [var.cd_prod_policy_file, var.cd_stage_policy_file] :
      anytrue([
        for statement in flatten([jsondecode(file(file_name)).Statement]) :
        contains(flatten([try(statement.Action, [])]), "iam:PassRole") &&
        anytrue([for resource in flatten([statement.Resource]) : strcontains(resource, "CanaryRole")])
      ])
    ])
    error_message = "No CD policy may pass a canary role."
  }
}
