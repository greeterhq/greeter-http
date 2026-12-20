# Requirement: The plan role reads like the drift role and trusts only pull requests of this repository
# Scenario: Only the plan role trusts a pull request subject
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/only-the-plan-role-trusts-a-pull-request-subject.tftest.hcl
#
# Reads the subjects of the five roles from shared.tfvars (plan-on-pull-request
# design.md D1): only plan_subjects holds a subject that ends in
# :pull_request, no subject holds a wildcard, and every subject of the other
# four roles is an environment or the main branch.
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

run "only_the_plan_role_trusts_a_pull_request_subject" {
  command = plan

  assert {
    condition     = length(var.plan_subjects) > 0 && alltrue([for subject in var.plan_subjects : endswith(subject, ":pull_request")])
    error_message = "plan_subjects must hold only pull_request subjects."
  }

  assert {
    condition = alltrue([
      for subject in concat(var.cd_prod_subjects, var.cd_stage_subjects, var.slo_report_subjects, var.drift_subjects) :
      !endswith(subject, ":pull_request")
    ])
    error_message = "Only plan_subjects may hold a subject that ends in :pull_request."
  }

  assert {
    condition = alltrue([
      for subject in concat(var.plan_subjects, var.cd_prod_subjects, var.cd_stage_subjects, var.slo_report_subjects, var.drift_subjects) :
      !strcontains(subject, "*")
    ])
    error_message = "No subject of any role may contain *."
  }

  assert {
    condition = alltrue([
      for subject in concat(var.cd_prod_subjects, var.cd_stage_subjects, var.slo_report_subjects, var.drift_subjects) :
      endswith(subject, ":environment:prod") || endswith(subject, ":environment:stage") || endswith(subject, ":ref:refs/heads/main")
    ])
    error_message = "Every subject of the other four roles must end in :environment:prod, :environment:stage or :ref:refs/heads/main."
  }
}
