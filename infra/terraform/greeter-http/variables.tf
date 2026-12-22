# Every value is set in <environment>.tfvars from
# ../inventory/greeter-http-<environment>.json, except the stage function memory
# (#73), and except lambda_zip, release_tag and root_ref, which CD (or the user,
# from the runbook) passes on the command line. The design.md D2 table gives the
# inventory source of each one.

# --- Release -------------------------------------------------------------------

# No default: every plan must say which release and which root it applies
# (deploy-with-terraform design.md D2). Both are also outputs, so state records
# them.

variable "release_tag" {
  type        = string
  description = "Tag of the release whose Lambda zip this plan applies, v<major>.<minor>.<patch>."

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.release_tag))
    error_message = "release_tag must be v<major>.<minor>.<patch>."
  }
}

variable "root_ref" {
  type        = string
  description = "Commit of this root that the plan applies, 40 lowercase hex characters."

  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.root_ref))
    error_message = "root_ref must be a full commit SHA: 40 lowercase hex characters."
  }
}

# --- Environment ---------------------------------------------------------------

variable "environment" {
  type        = string
  description = "Environment this root manages: stage or prod."

  validation {
    condition     = contains(["stage", "prod"], var.environment)
    error_message = "environment must be stage or prod."
  }
}

variable "stack_name" {
  type        = string
  description = "Name of the deleted SAM stack, greeter-http-<environment>. It is the Stack dimension of the request metrics."

  validation {
    condition     = var.stack_name == "greeter-http-${var.environment}"
    error_message = "stack_name must be greeter-http-<environment>."
  }
}

variable "region" {
  type        = string
  description = "AWS region of the environment."
}

variable "account_id" {
  type        = string
  description = "12-digit AWS account id of the environment. The provider refuses credentials for any other account."
}

# --- KMS key -------------------------------------------------------------------

variable "kms_key_id" {
  type        = string
  description = "Id of the live KMS key, the import id of module.kms_key."
}

variable "kms_key_description" {
  type        = string
  description = "Description of the live KMS key."
}

# --- Table ---------------------------------------------------------------------

variable "table_name" {
  type        = string
  description = "Name of the live greeting-counter table."
}

variable "ttl_attribute" {
  type        = string
  description = "TTL attribute of the live table."
}

variable "table_deletion_protection" {
  type        = bool
  description = "Deletion protection of the table: true in both environments. The user turns it on once with aws dynamodb update-table (detect-drift design.md D6), so a plan shows no table change."
}

# --- Function ------------------------------------------------------------------

variable "function_name" {
  type        = string
  description = "Name of the live Lambda function."
}

variable "function_log_group_name" {
  type        = string
  description = "Name of the function's live log group, the import id of its log group. The module names it /aws/lambda/<function_name>."

  validation {
    condition     = var.function_log_group_name == "/aws/lambda/${var.function_name}"
    error_message = "function_log_group_name must be /aws/lambda/<function_name>."
  }
}

variable "function_role_name" {
  type        = string
  description = "Name of the function's live execution role."
}

variable "function_data_policy_name" {
  type        = string
  description = "Name of the role's live inline policy that grants the DynamoDB and KMS actions."
}

variable "function_tracing_policy_name" {
  type        = string
  description = "Name of the role's live inline policy that grants the X-Ray actions."
}

variable "function_managed_policy_arns" {
  type        = list(string)
  description = "AWS-managed policies attached to the live role. The import blocks take the role's two attachments from this list by index."
}

variable "permission_statement_id" {
  type        = string
  description = "Statement id of the live permission that lets the API invoke the function."
}

variable "handler" {
  type        = string
  description = "Handler of the live function."
}

variable "runtime" {
  type        = string
  description = "Runtime of the live function."
}

variable "function_timeout" {
  type        = number
  description = "Timeout of the live function, in seconds."
}

variable "function_memory_size" {
  type        = number
  description = "Memory of the function, in MB. Stage sets 512 (#73); prod keeps the live 256."
}

variable "function_layers" {
  type        = list(string)
  description = "Layer version ARNs of the live function, in order."
}

variable "function_environment" {
  type        = map(string)
  description = "Environment variables of the live function. They hold configuration only, never a secret."
}

variable "function_tags" {
  type        = map(string)
  description = "Tags of the live function and role, without the aws: tags AWS manages."
}

variable "lambda_zip" {
  type        = string
  description = "Path to the function package built by bin/package-lambda. Its base64 SHA-256 is the function's source_code_hash."
}

variable "log_retention_days" {
  type        = number
  description = "Retention of both live log groups, in days."
}

# --- API -----------------------------------------------------------------------

variable "api_name" {
  type        = string
  description = "Name of the live HTTP API."
}

variable "api_id" {
  type        = string
  description = "Id of the live HTTP API, used in the import ids of the API and its parts."
}

variable "api_stage_name" {
  type        = string
  description = "Name of the live API stage, used in its import id. The module always manages the $default stage."

  validation {
    condition     = var.api_stage_name == "$default"
    error_message = "api_stage_name must be $default, the stage the module manages."
  }
}

variable "integration_id" {
  type        = string
  description = "Id of the live integration of the POST /greetings route, used in its import id."
}

variable "route_id" {
  type        = string
  description = "Id of the live POST /greetings route, used in its import id."
}

variable "access_log_group_name" {
  type        = string
  description = "Name of the live access log group of the API."
}

variable "routes" {
  type        = list(string)
  description = "Route keys of the live API."
}

variable "throttle_burst" {
  type        = number
  description = "Default route throttling burst limit of the live stage."
}

variable "throttle_rate" {
  type        = number
  description = "Default route throttling rate limit of the live stage."
}

variable "access_log_format" {
  type        = string
  description = "Access log format of the live stage, exactly as recorded."
}

variable "api_tags" {
  type        = map(string)
  description = "Tags of the live API and stage, without the aws: tags AWS manages."
}

# --- Paging topic and alarms ---------------------------------------------------

variable "topic_arn" {
  type        = string
  description = "ARN of the live paging topic, its import id."
}

variable "topic_name" {
  type        = string
  description = "Name of the live paging topic."
}

variable "topic_display_name" {
  type        = string
  description = "Display name of the live paging topic."
}

variable "alarm_email" {
  type        = string
  description = "Email subscribed to the paging topic. Empty: neither environment has a live subscription."
  sensitive   = true
}

variable "http_5xx_alarm_name" {
  type        = string
  description = "Name of the live HTTP 5xx alarm."
}

variable "http_latency_p95_alarm_name" {
  type        = string
  description = "Name of the live p95 latency alarm."
}

variable "fast_burn_long_alarm_name" {
  type        = string
  description = "Name of the live 1-hour fast-burn alarm."
}

variable "fast_burn_short_alarm_name" {
  type        = string
  description = "Name of the live 5-minute fast-burn alarm."
}

variable "slow_burn_long_alarm_name" {
  type        = string
  description = "Name of the live 6-hour slow-burn alarm."
}

variable "slow_burn_short_alarm_name" {
  type        = string
  description = "Name of the live 30-minute slow-burn alarm."
}

variable "fast_burn_page_alarm_name" {
  type        = string
  description = "Name of the live fast-burn page composite alarm."
}

variable "slow_burn_ticket_alarm_name" {
  type        = string
  description = "Name of the live slow-burn ticket composite alarm."
}

variable "canary_success_alarm_name" {
  type        = string
  description = "Name of the live canary success alarm."
}

variable "dashboard_name" {
  type        = string
  description = "Name of the live SLO dashboard."
}

# --- Canary --------------------------------------------------------------------

variable "canary_bucket_name" {
  type        = string
  description = "Name of the live canary artifacts bucket."
}

variable "canary_role_name" {
  type        = string
  description = "Name of the live canary execution role."
}

variable "canary_policy_name" {
  type        = string
  description = "Name of the canary role's live inline policy, used in its import id. The module always names it canary-permissions."

  validation {
    condition     = var.canary_policy_name == "canary-permissions"
    error_message = "canary_policy_name must be canary-permissions, the name the module uses."
  }
}

variable "canary_name" {
  type        = string
  description = "Name of the live Synthetics canary."
}

variable "canary_schedule" {
  type        = string
  description = "Schedule expression of the live canary."
}

variable "canary_runtime_version" {
  type        = string
  description = "Runtime version of the live canary."
}

variable "canary_artifact_expiration_days" {
  type        = number
  description = "Expiration, in days, of the live canary artifacts bucket's lifecycle rule."
}
