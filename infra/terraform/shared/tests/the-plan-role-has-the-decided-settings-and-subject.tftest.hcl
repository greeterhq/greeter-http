# Requirement: The plan role reads like the drift role and trusts only pull requests of this repository
# Scenario: The plan role has the decided settings and subject
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/the-plan-role-has-the-decided-settings-and-subject.tftest.hcl
#
# A test cannot read resources inside a module, so this checks the root
# variables module "plan_role" receives (plan-on-pull-request design.md D1).
# Every role takes the root's one var.oidc_provider_arn; this checks that it
# is the live provider ARN in ../inventory/shared.json.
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

run "the_plan_role_has_the_decided_settings_and_subject" {
  command = plan

  assert {
    condition     = var.plan_role_name == "greeter-http-plan"
    error_message = "plan_role_name must be greeter-http-plan."
  }

  assert {
    condition     = var.plan_description == "Read-only plan on pull request for greeterhq/greeter-http"
    error_message = "plan_description must be the decided plan role description."
  }

  assert {
    condition     = var.plan_policy_name == "greeter-http-plan"
    error_message = "plan_policy_name must be greeter-http-plan."
  }

  assert {
    condition     = var.plan_subjects == tolist(["repo:greeterhq@343557488/greeter-http@1411751625:pull_request"])
    error_message = "plan_subjects must be exactly this repository's pull_request subject."
  }

  assert {
    condition     = var.oidc_provider_arn == jsondecode(file("../inventory/shared.json")).oidc_providers[0].Arn
    error_message = "oidc_provider_arn, which every role uses, must be the live OIDC provider in shared.json."
  }
}
