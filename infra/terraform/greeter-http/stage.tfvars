# greeter-http stage: the live values of every resource the root adopts.
# Every value below is taken from ../inventory/greeter-http-stage.json, except
# function_memory_size (#73) and table_deletion_protection
# (design.md D2 and D3 give the source of each). lambda_zip is not here: pass
# the package built by bin/package-lambda with -var "lambda_zip=$PWD/tmp/...".
# No secret, token or email address belongs in this file.

environment                  = "stage"
stack_name                   = "greeter-http-stage"
region                       = "eu-west-2"
account_id                   = "757721680185"
kms_key_id                   = "2a54f3d7-06f7-4014-822a-d371a79d53f3"
kms_key_description          = "greeter-http CMK for logs and Lambda env var encryption."
table_name                   = "greeter-http-stage-GreetingsTable-OIWBVGR90REH"
ttl_attribute                = "expires_at"
table_deletion_protection    = true
function_name                = "greeter-http-stage-GreeterFunction-rGRRmhqF9xNr"
function_log_group_name      = "/aws/lambda/greeter-http-stage-GreeterFunction-rGRRmhqF9xNr"
function_role_name           = "greeter-http-stage-GreeterFunctionRole-VAQlHTiDOMTL"
function_data_policy_name    = "GreeterFunctionRolePolicy0"
function_tracing_policy_name = "GreeterFunctionRolePolicy1"
function_managed_policy_arns = [
  "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole",
  "arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess",
]
permission_statement_id = "greeter-http-stage-GreeterFunctionPostGreetingPermission-Dms7YcsU3q9N"
handler                 = "lambda_function.handler"
runtime                 = "ruby3.3"
function_timeout        = 10
# #73: 512 MB to compare with the 256 MB the inventory records.
function_memory_size = 512
function_layers = [
  "arn:aws:lambda:eu-west-2:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4",
]
function_environment = {
  "OTEL_SERVICE_NAME"                  = "greeter-http"
  "GREETER_IDEMPOTENCY_TTL_SECONDS"    = "86400"
  "GREETER_STACK_NAME"                 = "greeter-http-stage"
  "GREETER_TABLE_NAME"                 = "greeter-http-stage-GreetingsTable-OIWBVGR90REH"
  "OPENTELEMETRY_COLLECTOR_CONFIG_URI" = "/var/task/collector.yaml"
  "GREETER_DYNAMODB_ENDPOINT"          = ""
  "OTEL_EXPORTER_OTLP_ENDPOINT"        = "http://localhost:4318"
}
function_tags = {
  "lambda:createdBy" = "SAM"
}
log_retention_days    = 14
api_name              = "greeter-http-stage"
api_id                = "lt3r6l2x4k"
api_stage_name        = "$default"
integration_id        = "7z9gcz7"
route_id              = "x44mvt4"
access_log_group_name = "/aws/apigateway/greeter-http-stage-access"
routes = [
  "POST /greetings",
]
throttle_burst    = 50
throttle_rate     = 25
access_log_format = "{\"requestId\":\"$context.requestId\",\"ip\":\"$context.identity.sourceIp\", \"requestTime\":\"$context.requestTime\",\"httpMethod\":\"$context.httpMethod\", \"routeKey\":\"$context.routeKey\",\"status\":\"$context.status\", \"protocol\":\"$context.protocol\",\"responseLength\":\"$context.responseLength\", \"integrationLatency\":\"$context.integrationLatency\"}"
api_tags = {
  "httpapi:createdBy" = "SAM"
}
topic_arn                       = "arn:aws:sns:eu-west-2:757721680185:greeter-http-stage-PagingTopic-Li4onkxXukLd"
topic_name                      = "greeter-http-stage-PagingTopic-Li4onkxXukLd"
topic_display_name              = "greeter-http paging alarms"
alarm_email                     = ""
http_5xx_alarm_name             = "greeter-http-stage-Http5xxAlarm-DFfKByYbCoM3"
http_latency_p95_alarm_name     = "greeter-http-stage-HttpLatencyP95Alarm-QSpFRMVT2otl"
fast_burn_long_alarm_name       = "greeter-http-stage-FastBurn1hAlarm-KVZWMhbF3zCN"
fast_burn_short_alarm_name      = "greeter-http-stage-FastBurn5mAlarm-7ZvxqMjS41IA"
slow_burn_long_alarm_name       = "greeter-http-stage-SlowBurn6hAlarm-zwa1pCuk8TPJ"
slow_burn_short_alarm_name      = "greeter-http-stage-SlowBurn30mAlarm-IMqdr2MQ1q09"
fast_burn_page_alarm_name       = "greeter-http-stage-FastBurnPageAlarm-Jge3yqaPsuAJ"
slow_burn_ticket_alarm_name     = "greeter-http-stage-SlowBurnTicketAlarm-DOteaqFqfkeO"
canary_success_alarm_name       = "greeter-http-stage-CanarySuccessAlarm-rfZC9stTw1Yd"
dashboard_name                  = "greeter-http-stage-slo"
canary_bucket_name              = "greeter-http-stage-canaryartifactsbucket-cbj88xcip3so"
canary_role_name                = "greeter-http-stage-CanaryRole-OWGmjXYfjgmp"
canary_policy_name              = "canary-permissions"
canary_name                     = "greeter-http-stage"
canary_schedule                 = "rate(5 minutes)"
canary_runtime_version          = "syn-nodejs-puppeteer-9.0"
canary_artifact_expiration_days = 30
