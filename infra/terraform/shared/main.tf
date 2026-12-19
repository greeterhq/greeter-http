# The GitHub OIDC roles of greeter-http (design.md D1): one CD role per
# environment, the read-only drift role and the SLO report role.
# greeter-http-cd-deploy (the prod role) and greeter-http-slo-report are
# adopted by import (imports.tf); greeter-http-cd-stage and greeter-http-drift
# are created. Each role's inline policy is a file in
# policies/, checked by the validations in variables.tf. path and
# max_session_duration are left at the module defaults, / and 3600, which are
# the live values.

module "cd_prod_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

  role_name         = var.cd_prod_role_name
  description       = var.cd_prod_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.cd_prod_subjects
  policy_name       = var.cd_prod_policy_name
  policy_json       = file("${path.module}/${var.cd_prod_policy_file}")
}

module "cd_stage_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

  role_name         = var.cd_stage_role_name
  description       = var.cd_stage_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.cd_stage_subjects
  policy_name       = var.cd_stage_policy_name
  policy_json       = file("${path.module}/${var.cd_stage_policy_file}")
}

# The read-only drift role (detect-drift design.md D1): created, not imported.
# It trusts the main branch only, as the SLO report role does, and its policy
# is checked by the drift_policy_file validations in variables.tf.
module "drift_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

  role_name         = var.drift_role_name
  description       = var.drift_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.drift_subjects
  policy_name       = var.drift_policy_name
  policy_json       = file("${path.module}/${var.drift_policy_file}")
}

module "slo_report_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=2ea83eaebbbd528d61875803761bb2b8db5983e8"

  role_name         = var.slo_report_role_name
  description       = var.slo_report_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.slo_report_subjects
  policy_name       = var.slo_report_policy_name
  policy_json       = file("${path.module}/${var.slo_report_policy_file}")
}
