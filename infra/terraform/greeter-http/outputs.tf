output "api_endpoint" {
  description = "Endpoint URL of the environment's HTTP API."
  value       = module.api.api_endpoint
}

output "function_name" {
  description = "Name of the greeter Lambda function."
  value       = module.api.function_name
}

output "table_name" {
  description = "Name of the greeting-counter table."
  value       = module.counter.table_name
}
