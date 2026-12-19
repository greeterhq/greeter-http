# Requirement: The drift role can only read both environments' resources and service state
# A plan-time check of the drift policy file (detect-drift design.md D1, D2).
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/the-drift-policy-is-read-only.tftest.hcl
#
# Plans with the real policies/drift.json (the variable default). The plan
# must succeed, so every validation of drift_policy_file passes, and every
# action must be a read, with no statement naming a lock file or the shared
# state. spec/infra/drift_policy_spec.rb checks the same file statically.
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

run "the_drift_policy_holds_only_reads" {
  command = plan

  assert {
    condition     = var.drift_policy_file == "policies/drift.json"
    error_message = "The plan must use the real drift policy file."
  }

  assert {
    condition = alltrue([
      for statement in flatten([jsondecode(file(var.drift_policy_file)).Statement]) :
      alltrue([
        for action in flatten([statement.Action]) :
        can(regex("^[a-z0-9-]+:(Get|List|Describe)", action)) || contains(["apigateway:GET", "kms:Decrypt"], action)
      ])
    ])
    error_message = "drift.json allows an action that is not a read."
  }

  assert {
    condition = alltrue([
      for statement in flatten([jsondecode(file(var.drift_policy_file)).Statement]) :
      alltrue([
        for resource in flatten([try(statement.Resource, [])]) :
        !strcontains(resource, ".tflock") && !strcontains(resource, "greeter-http/shared.tfstate")
      ])
    ])
    error_message = "drift.json names a lock file or the shared state."
  }
}
