# Requirement: The drift role can only read both environments' resources and service state
# Scenario: A write in the drift policy fails the plan
#
# Run from infra/terraform/shared:
#   terraform test -var-file=shared.tfvars -filter=tests/a-write-in-the-drift-policy-fails-the-plan.tftest.hcl
#
# Each run points drift_policy_file at a fixture that allows one write. The
# plan must fail on that variable's read-only validation (detect-drift
# design.md D1).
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

run "passrole_fails_the_drift_policy" {
  command = plan

  variables {
    drift_policy_file = "tests/fixtures/drift-passrole.json"
  }

  expect_failures = [var.drift_policy_file]
}

run "put_object_fails_the_drift_policy" {
  command = plan

  variables {
    drift_policy_file = "tests/fixtures/drift-put-object.json"
  }

  expect_failures = [var.drift_policy_file]
}

run "update_function_code_fails_the_drift_policy" {
  command = plan

  variables {
    drift_policy_file = "tests/fixtures/drift-update-function-code.json"
  }

  expect_failures = [var.drift_policy_file]
}
