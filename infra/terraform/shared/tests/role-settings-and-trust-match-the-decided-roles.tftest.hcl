# Requirement: The shared root adopts the GitHub OIDC roles by import
# Scenario: Role settings and trust match the decided roles
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/role-settings-and-trust-match-the-decided-roles.tftest.hcl
#
# A test cannot read resources inside a module (design.md Context), so this
# checks the root variables the modules receive against the live inventory
# and the decided stage role (design.md D2). Path and maximum session duration
# are not root variables: main.tf must leave them at the module defaults, / and
# 3600, which are the live values.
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

run "the_roles_have_the_decided_settings_and_trust" {
  command = plan

  assert {
    condition     = var.oidc_provider_arn == jsondecode(file("../inventory/shared.json")).oidc_providers[0].Arn
    error_message = "oidc_provider_arn must be the live OIDC provider in shared.json."
  }

  # --- prod CD role: the live greeter-http-cd-deploy, prod subject only ---------

  assert {
    condition     = var.cd_prod_role_name == jsondecode(file("../inventory/shared.json")).cd_role.role.RoleName
    error_message = "cd_prod_role_name must be the live role name in shared.json."
  }

  assert {
    condition     = var.cd_prod_description == jsondecode(file("../inventory/shared.json")).cd_role.role.Description
    error_message = "cd_prod_description must be the live description in shared.json, unchanged."
  }

  assert {
    condition     = var.cd_prod_policy_name == one(keys(jsondecode(file("../inventory/shared.json")).cd_role.inline_policies))
    error_message = "cd_prod_policy_name must be the live inline policy name in shared.json."
  }

  assert {
    condition     = var.cd_prod_subjects == tolist(["repo:greeterhq@343557488/greeter-http@1411751625:environment:prod"])
    error_message = "cd_prod_subjects must be exactly the prod environment subject."
  }

  # --- stage CD role: created by this change -----------------------------------

  assert {
    condition     = var.cd_stage_role_name == "greeter-http-cd-stage"
    error_message = "cd_stage_role_name must be greeter-http-cd-stage."
  }

  assert {
    condition     = var.cd_stage_description == "OIDC deploy role for greeterhq/greeter-http CD (stage)"
    error_message = "cd_stage_description must be the decided stage description."
  }

  assert {
    condition     = var.cd_stage_policy_name == "greeter-http-cd-stage"
    error_message = "cd_stage_policy_name must be greeter-http-cd-stage."
  }

  assert {
    condition     = var.cd_stage_subjects == tolist(["repo:greeterhq@343557488/greeter-http@1411751625:environment:stage"])
    error_message = "cd_stage_subjects must be exactly the stage environment subject."
  }

  # --- SLO report role: the live role, unchanged --------------------------------

  assert {
    condition     = var.slo_report_role_name == jsondecode(file("../inventory/shared.json")).slo_report_role.role.RoleName
    error_message = "slo_report_role_name must be the live role name in shared.json."
  }

  assert {
    condition     = var.slo_report_description == null && !can(jsondecode(file("../inventory/shared.json")).slo_report_role.role.Description)
    error_message = "slo_report_description must be null: the live role has no description."
  }

  assert {
    condition     = var.slo_report_policy_name == one(keys(jsondecode(file("../inventory/shared.json")).slo_report_role.inline_policies))
    error_message = "slo_report_policy_name must be the live inline policy name in shared.json."
  }

  assert {
    condition = var.slo_report_subjects == tolist([
      jsondecode(file("../inventory/shared.json")).slo_report_role.role.AssumeRolePolicyDocument.Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"]
    ])
    error_message = "slo_report_subjects must be exactly the live SLO role subject."
  }

  # --- path and maximum session duration ---------------------------------------

  assert {
    condition = alltrue([
      for role in ["cd_role", "slo_report_role"] :
      jsondecode(file("../inventory/shared.json"))[role].role.Path == "/" &&
      jsondecode(file("../inventory/shared.json"))[role].role.MaxSessionDuration == 3600
    ])
    error_message = "The live roles must have path / and 3600 seconds, the module defaults."
  }

  assert {
    condition     = length(regexall("(?m)^\\s*(path|max_session_duration)\\s*=", file("main.tf"))) == 0
    error_message = "main.tf must leave path and max_session_duration at the module defaults, / and 3600."
  }
}
