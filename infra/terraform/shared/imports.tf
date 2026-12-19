# One import block per live resource (design.md D3): the prod CD role, the SLO
# report role and their inline policies. Every id is built only from variables
# set in shared.tfvars. module.cd_stage_role has no import block: its role and
# policy are the only resources the first apply creates, which
# bin/tf-plan-check --shared enforces on the real plan. module.drift_role has
# none either: detect-drift creates it, and the shared gate accepts a plan
# that only creates its role and policy.

import {
  to = module.cd_prod_role.aws_iam_role.this
  id = var.cd_prod_role_name
}

import {
  to = module.cd_prod_role.aws_iam_role_policy.this
  id = "${var.cd_prod_role_name}:${var.cd_prod_policy_name}"
}

import {
  to = module.slo_report_role.aws_iam_role.this
  id = var.slo_report_role_name
}

import {
  to = module.slo_report_role.aws_iam_role_policy.this
  id = "${var.slo_report_role_name}:${var.slo_report_policy_name}"
}
