# Every value is set in shared.tfvars from ../inventory/shared.json (the live
# prod CD role and SLO report role) and the decided stage role values
# (design.md D2). The policies are files in policies/; the validations below
# run on every plan, so a T4 or T5 violation fails the plan (design.md D4).

# --- Account ---------------------------------------------------------------------

variable "region" {
  type        = string
  description = "AWS region of the roles' account."
}

variable "account_id" {
  type        = string
  description = "12-digit AWS account id. The provider refuses credentials for any other account."
}

variable "oidc_provider_arn" {
  type        = string
  description = "ARN of the account's existing GitHub OIDC provider. It is trusted, never created."
}

# --- prod CD role --------------------------------------------------------------

variable "cd_prod_role_name" {
  type        = string
  description = "Name of the prod CD role."
}

variable "cd_prod_description" {
  type        = string
  description = "Description of the prod CD role."
}

variable "cd_prod_policy_name" {
  type        = string
  description = "Name of the prod CD role's inline policy."
}

variable "cd_prod_subjects" {
  type        = list(string)
  description = "OIDC subjects the prod CD role trusts: exactly the prod environment's subject."
}

variable "cd_prod_function_role_arn" {
  type        = string
  description = "ARN of the prod function role, the only role the prod CD policy may pass (T5)."

  validation {
    condition     = can(regex("^arn:aws:iam::[0-9]{12}:role/greeter-http-prod-[A-Za-z0-9+=,.@_-]+$", var.cd_prod_function_role_arn))
    error_message = "cd_prod_function_role_arn must be the ARN of a greeter-http-prod role, with no wildcard."
  }
}

variable "cd_prod_policy_file" {
  type        = string
  description = "Path, relative to this root, of the prod CD role's Terraform deploy policy (design.md D4)."
  default     = "policies/cd-deploy-prod.json"

  # S9: only the reviewed policies/ directory, or test fixtures.
  validation {
    condition     = (startswith(var.cd_prod_policy_file, "policies/") || startswith(var.cd_prod_policy_file, "tests/fixtures/")) && !strcontains(var.cd_prod_policy_file, "..")
    error_message = "cd_prod_policy_file must start with policies/ or tests/fixtures/ and contain no \"..\"."
  }

  # T4: Resource exactly "*" only for actions with no resource-level scope.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.cd_prod_policy_file}")).Statement]) :
      !contains(flatten([try(statement.Resource, [])]), "*") ||
      alltrue([for action in flatten([try(statement.Action, [])]) : contains(["logs:DescribeLogGroups"], action)])
    ]), false)
    error_message = "T4: a statement with Resource \"*\" may hold only logs:DescribeLogGroups."
  }

  # T5: iam:PassRole only on the prod function role, only to Lambda.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.cd_prod_policy_file}")).Statement]) :
      !contains(flatten([try(statement.Action, [])]), "iam:PassRole") || (
        length(flatten([try(statement.Resource, [])])) == 1 &&
        one(flatten([try(statement.Resource, [])])) == var.cd_prod_function_role_arn &&
        try(statement.Condition.StringEquals["iam:PassedToService"], "") == "lambda.amazonaws.com"
      )
    ]), false)
    error_message = "T5: iam:PassRole must name exactly cd_prod_function_role_arn, with StringEquals iam:PassedToService lambda.amazonaws.com."
  }

  # No wildcard action, and no NotAction or NotResource.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.cd_prod_policy_file}")).Statement]) :
      !can(statement.NotAction) && !can(statement.NotResource) &&
      alltrue([for action in flatten([try(statement.Action, [])]) : !strcontains(action, "*")])
    ]), false)
    error_message = "The prod CD policy may have no wildcard action, NotAction or NotResource."
  }
}

# --- stage CD role -------------------------------------------------------------

variable "cd_stage_role_name" {
  type        = string
  description = "Name of the stage CD role."
}

variable "cd_stage_description" {
  type        = string
  description = "Description of the stage CD role."
}

variable "cd_stage_policy_name" {
  type        = string
  description = "Name of the stage CD role's inline policy."
}

variable "cd_stage_subjects" {
  type        = list(string)
  description = "OIDC subjects the stage CD role trusts: exactly the stage environment's subject."
}

variable "cd_stage_function_role_arn" {
  type        = string
  description = "ARN of the stage function role, the only role the stage CD policy may pass (T5)."

  validation {
    condition     = can(regex("^arn:aws:iam::[0-9]{12}:role/greeter-http-stage-[A-Za-z0-9+=,.@_-]+$", var.cd_stage_function_role_arn))
    error_message = "cd_stage_function_role_arn must be the ARN of a greeter-http-stage role, with no wildcard."
  }
}

variable "cd_stage_policy_file" {
  type        = string
  description = "Path, relative to this root, of the stage CD role's Terraform deploy policy (design.md D4)."
  default     = "policies/cd-deploy-stage.json"

  # S9: only the reviewed policies/ directory, or test fixtures.
  validation {
    condition     = (startswith(var.cd_stage_policy_file, "policies/") || startswith(var.cd_stage_policy_file, "tests/fixtures/")) && !strcontains(var.cd_stage_policy_file, "..")
    error_message = "cd_stage_policy_file must start with policies/ or tests/fixtures/ and contain no \"..\"."
  }

  # T4: Resource exactly "*" only for actions with no resource-level scope.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.cd_stage_policy_file}")).Statement]) :
      !contains(flatten([try(statement.Resource, [])]), "*") ||
      alltrue([for action in flatten([try(statement.Action, [])]) : contains(["logs:DescribeLogGroups"], action)])
    ]), false)
    error_message = "T4: a statement with Resource \"*\" may hold only logs:DescribeLogGroups."
  }

  # T5: iam:PassRole only on the stage function role, only to Lambda.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.cd_stage_policy_file}")).Statement]) :
      !contains(flatten([try(statement.Action, [])]), "iam:PassRole") || (
        length(flatten([try(statement.Resource, [])])) == 1 &&
        one(flatten([try(statement.Resource, [])])) == var.cd_stage_function_role_arn &&
        try(statement.Condition.StringEquals["iam:PassedToService"], "") == "lambda.amazonaws.com"
      )
    ]), false)
    error_message = "T5: iam:PassRole must name exactly cd_stage_function_role_arn, with StringEquals iam:PassedToService lambda.amazonaws.com."
  }

  # No wildcard action, and no NotAction or NotResource.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.cd_stage_policy_file}")).Statement]) :
      !can(statement.NotAction) && !can(statement.NotResource) &&
      alltrue([for action in flatten([try(statement.Action, [])]) : !strcontains(action, "*")])
    ]), false)
    error_message = "The stage CD policy may have no wildcard action, NotAction or NotResource."
  }
}

# --- drift role (detect-drift design.md D1) --------------------------------------

variable "drift_role_name" {
  type        = string
  description = "Name of the read-only drift role."
}

variable "drift_description" {
  type        = string
  description = "Description of the read-only drift role."
}

variable "drift_policy_name" {
  type        = string
  description = "Name of the drift role's inline policy."
}

variable "drift_subjects" {
  type        = list(string)
  description = "OIDC subjects the drift role trusts: exactly this repository's main branch, as for the SLO report role."
}

variable "drift_policy_file" {
  type        = string
  description = "Path, relative to this root, of the drift role's read-only policy (detect-drift design.md D2)."
  default     = "policies/drift.json"

  validation {
    condition     = (startswith(var.drift_policy_file, "policies/") || startswith(var.drift_policy_file, "tests/fixtures/")) && !strcontains(var.drift_policy_file, "..")
    error_message = "drift_policy_file must start with policies/ or tests/fixtures/ and contain no \"..\"."
  }

  # T4: Resource exactly "*" only for actions with no resource-level scope.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.drift_policy_file}")).Statement]) :
      !contains(flatten([try(statement.Resource, [])]), "*") ||
      alltrue([for action in flatten([try(statement.Action, [])]) : contains(["logs:DescribeLogGroups"], action)])
    ]), false)
    error_message = "T4: a statement with Resource \"*\" may hold only logs:DescribeLogGroups."
  }

  # No wildcard action, and no NotAction or NotResource.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.drift_policy_file}")).Statement]) :
      !can(statement.NotAction) && !can(statement.NotResource) &&
      alltrue([for action in flatten([try(statement.Action, [])]) : !strcontains(action, "*")])
    ]), false)
    error_message = "The drift policy may have no wildcard action, NotAction or NotResource."
  }

  # Read-only: every action is a Get, List or Describe, or apigateway:GET or
  # kms:Decrypt. That rules out iam:PassRole and every write.
  validation {
    condition = try(alltrue([
      for statement in flatten([jsondecode(file("${path.module}/${var.drift_policy_file}")).Statement]) :
      alltrue([
        for action in flatten([try(statement.Action, [])]) :
        can(regex("^[a-z0-9-]+:(Get|List|Describe)", action)) || contains(["apigateway:GET", "kms:Decrypt"], action)
      ])
    ]), false)
    error_message = "The drift policy may hold only reads: Get, List or Describe actions, apigateway:GET and kms:Decrypt."
  }
}

# --- plan role (plan-on-pull-request design.md D1, D2) ---------------------------
# The plan role's policy is drift_policy_file, so it has no policy file
# variable of its own.

variable "plan_role_name" {
  type        = string
  description = "Name of the read-only role that plans pull requests."
}

variable "plan_description" {
  type        = string
  description = "Description of the read-only plan role."
}

variable "plan_policy_name" {
  type        = string
  description = "Name of the plan role's inline policy."
}

variable "plan_subjects" {
  type        = list(string)
  description = "OIDC subjects the plan role trusts: exactly this repository's pull_request subject."
}

# --- SLO report role -------------------------------------------------------------

variable "slo_report_role_name" {
  type        = string
  description = "Name of the SLO report role."
}

variable "slo_report_description" {
  type        = string
  description = "Description of the SLO report role. The live role has none."
  default     = null
}

variable "slo_report_policy_name" {
  type        = string
  description = "Name of the SLO report role's inline policy."
}

variable "slo_report_subjects" {
  type        = list(string)
  description = "OIDC subjects the SLO report role trusts: exactly this repository's main branch."
}

variable "slo_report_policy_file" {
  type        = string
  description = "Path, relative to this root, of the SLO report role's policy."
  default     = "policies/slo-report.json"

  validation {
    condition     = (startswith(var.slo_report_policy_file, "policies/") || startswith(var.slo_report_policy_file, "tests/fixtures/")) && !strcontains(var.slo_report_policy_file, "..")
    error_message = "slo_report_policy_file must start with policies/ or tests/fixtures/ and contain no \"..\"."
  }
}
