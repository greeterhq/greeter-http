output "cd_prod_role_arn" {
  description = "ARN of the prod CD role, greeter-http-cd-deploy."
  value       = module.cd_prod_role.role_arn
}

output "cd_stage_role_arn" {
  description = "ARN of the stage CD role, greeter-http-cd-stage."
  value       = module.cd_stage_role.role_arn
}

output "drift_role_arn" {
  description = "ARN of the read-only drift role, greeter-http-drift. Set it as the repository variable AWS_DRIFT_ROLE_ARN."
  value       = module.drift_role.role_arn
}

output "plan_role_arn" {
  description = "ARN of the read-only plan role, greeter-http-plan. Set it as the repository variable AWS_PLAN_ROLE_ARN."
  value       = module.plan_role.role_arn
}

output "slo_report_role_arn" {
  description = "ARN of the SLO report role, greeter-http-slo-report."
  value       = module.slo_report_role.role_arn
}
