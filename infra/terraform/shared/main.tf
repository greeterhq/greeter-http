# The GitHub OIDC roles of greeter-http (design.md D1): one CD role per
# environment, the read-only drift role, the read-only plan role and the SLO
# report role. greeter-http-cd-deploy (the prod role) and
# greeter-http-slo-report are adopted by import (imports.tf);
# greeter-http-cd-stage, greeter-http-drift and greeter-http-plan are created.
# Each role's inline policy is a file in
# policies/, checked by the validations in variables.tf. path and
# max_session_duration are left at the module defaults, / and 3600, which are
# the live values.

# The one place that names the greeter-infra-modules version. Every module
# source below ends in ?ref=${local.module_ref}.
locals {
  module_ref = "6377b585b18405b632073899bdedde424a66c958" # v0.2.0
}

module "cd_prod_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}"

  role_name         = var.cd_prod_role_name
  description       = var.cd_prod_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.cd_prod_subjects
  policy_name       = var.cd_prod_policy_name
  policy_json       = file("${path.module}/${var.cd_prod_policy_file}")
}

module "cd_stage_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}"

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
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}"

  role_name         = var.drift_role_name
  description       = var.drift_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.drift_subjects
  policy_name       = var.drift_policy_name
  policy_json       = file("${path.module}/${var.drift_policy_file}")
}

# The read-only plan role (plan-on-pull-request design.md D1, D2): created, not
# imported. It trusts only this repository's pull_request subject. Its policy
# is policies/drift.json, read through var.drift_policy_file on purpose: a
# plan needs exactly the reads a nightly drift plan needs, a copy would drift
# from the original, and the drift_policy_file validations then guard both
# roles. Widening drift.json widens both roles.
module "plan_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}"

  role_name         = var.plan_role_name
  description       = var.plan_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.plan_subjects
  policy_name       = var.plan_policy_name
  policy_json       = file("${path.module}/${var.drift_policy_file}")
}

module "slo_report_role" {
  source = "git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}"

  role_name         = var.slo_report_role_name
  description       = var.slo_report_description
  oidc_provider_arn = var.oidc_provider_arn
  subjects          = var.slo_report_subjects
  policy_name       = var.slo_report_policy_name
  policy_json       = file("${path.module}/${var.slo_report_policy_file}")
}
