# greeter-http prod: the live values of every resource the root adopts.
# Every value below is taken from ../inventory/greeter-http-prod.json
# (design.md D2 and D3 give the source of each). lambda_zip is not here: pass
# the package built by bin/package-lambda with -var "lambda_zip=$PWD/tmp/...".
# No secret, token or email address belongs in this file.

environment                  = "prod"
stack_name                   = "greeter-http-prod"
region                       = "eu-west-2"
account_id                   = "757721680185"
kms_key_id                   = "0bcfd03b-fc20-4683-b52c-0d5981e7b296"
kms_key_description          = "greeter-http CMK for logs and Lambda env var encryption."
table_name                   = "greeter-http-prod-GreetingsTable-1UG4GQFCBKEED"
ttl_attribute                = "expires_at"
table_deletion_protection    = false
function_name                = "greeter-http-prod-GreeterFunction-Uplk6xGT3iiH"
function_log_group_name      = "/aws/lambda/greeter-http-prod-GreeterFunction-Uplk6xGT3iiH"
function_role_name           = "greeter-http-prod-GreeterFunctionRole-GVo2ITsadOWG"
function_data_policy_name    = "GreeterFunctionRolePolicy0"
function_tracing_policy_name = "GreeterFunctionRolePolicy1"
function_managed_policy_arns = [
  "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole",
  "arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess",
]
permission_statement_id = "greeter-http-prod-GreeterFunctionPostGreetingPermission-8lANZkHaQz9h"
handler                 = "lambda_function.handler"
runtime                 = "ruby3.3"
function_timeout        = 10
function_memory_size    = 256
function_layers = [
  "arn:aws:lambda:eu-west-2:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4",
]
function_environment = {
  "OTEL_SERVICE_NAME"                  = "greeter-http"
  "GREETER_IDEMPOTENCY_TTL_SECONDS"    = "86400"
  "GREETER_STACK_NAME"                 = "greeter-http-prod"
  "GREETER_TABLE_NAME"                 = "greeter-http-prod-GreetingsTable-1UG4GQFCBKEED"
  "OPENTELEMETRY_COLLECTOR_CONFIG_URI" = "/var/task/collector.yaml"
  "GREETER_DYNAMODB_ENDPOINT"          = ""
  "OTEL_EXPORTER_OTLP_ENDPOINT"        = "http://localhost:4318"
}
function_tags = {
  "lambda:createdBy" = "SAM"
}
log_retention_days    = 14
api_name              = "greeter-http-prod"
api_id                = "dhsuw1brrc"
api_stage_name        = "$default"
integration_id        = "li03wya"
route_id              = "tw83gvq"
access_log_group_name = "/aws/apigateway/greeter-http-prod-access"
routes = [
  "POST /greetings",
]
throttle_burst    = 50
throttle_rate     = 25
access_log_format = "{\"requestId\":\"$context.requestId\",\"ip\":\"$context.identity.sourceIp\", \"requestTime\":\"$context.requestTime\",\"httpMethod\":\"$context.httpMethod\", \"routeKey\":\"$context.routeKey\",\"status\":\"$context.status\", \"protocol\":\"$context.protocol\",\"responseLength\":\"$context.responseLength\", \"integrationLatency\":\"$context.integrationLatency\"}"
api_tags = {
  "httpapi:createdBy" = "SAM"
}
topic_arn                       = "arn:aws:sns:eu-west-2:757721680185:greeter-http-prod-PagingTopic-2Ep2r5BZOrWH"
topic_name                      = "greeter-http-prod-PagingTopic-2Ep2r5BZOrWH"
topic_display_name              = "greeter-http paging alarms"
alarm_email                     = ""
http_5xx_alarm_name             = "greeter-http-prod-Http5xxAlarm-HUiYDfFasT4m"
http_latency_p95_alarm_name     = "greeter-http-prod-HttpLatencyP95Alarm-CwXju4Yi0h4E"
fast_burn_long_alarm_name       = "greeter-http-prod-FastBurn1hAlarm-3XpjlWXKHIJt"
fast_burn_short_alarm_name      = "greeter-http-prod-FastBurn5mAlarm-uno5ARnfS22I"
slow_burn_long_alarm_name       = "greeter-http-prod-SlowBurn6hAlarm-cE7kArmly5Ha"
slow_burn_short_alarm_name      = "greeter-http-prod-SlowBurn30mAlarm-uc39K1g9E33W"
fast_burn_page_alarm_name       = "greeter-http-prod-FastBurnPageAlarm-6WsXZ810JFG2"
slow_burn_ticket_alarm_name     = "greeter-http-prod-SlowBurnTicketAlarm-UWcbAqFfMu16"
canary_success_alarm_name       = "greeter-http-prod-CanarySuccessAlarm-1DPhumhqZm5b"
dashboard_name                  = "greeter-http-prod-slo"
canary_bucket_name              = "greeter-http-prod-canaryartifactsbucket-zfutxzcru1t1"
canary_role_name                = "greeter-http-prod-CanaryRole-tdg3M0QQPhC1"
canary_policy_name              = "canary-permissions"
canary_name                     = "greeter-http-prod"
canary_schedule                 = "rate(5 minutes)"
canary_runtime_version          = "syn-nodejs-puppeteer-9.0"
canary_artifact_expiration_days = 30
