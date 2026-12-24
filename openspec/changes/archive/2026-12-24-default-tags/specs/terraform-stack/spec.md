# Spec Delta

## MODIFIED Requirements

### Requirement: Every module input reproduces the live value

Every module input SHALL equal the live value in the environment's inventory, including names, tags, runtime, memory 256, timeout, layers, environment variables, log retention, the KMS key description, table settings, alarms, dashboard, canary and bucket, except deletion protection, which SHALL be `true` (detect-drift design.md D6). `alarm_email` SHALL be `""` because neither environment has a live subscription.

#### Scenario: Physical names match the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** the key, table, function, role, policy, API, log group, statement, topic, alarm, dashboard, bucket, canary role and canary names equal the environment's inventory values

#### Scenario: Function configuration matches the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** handler, runtime `ruby3.3`, memory 256, timeout 10, the layer ARNs, all seven environment variables and the managed policy ARNs equal the environment's inventory values

#### Scenario: Logs, table and API stage settings match the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** log retention is 14 days, deletion protection is `true`, the TTL attribute is `expires_at`, the throttle burst is 50, the throttle rate is 25 and the access log format equals the live stage's format

#### Scenario: Tags match the inventory

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** the function tags are `lambda:createdBy = SAM`, the API tags are `httpapi:createdBy = SAM` and the shared tags are empty

#### Scenario: No alarm email is subscribed

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** `alarm_email` is `""` and the environment's inventory lists no topic subscription

## ADDED Requirements

### Requirement: Every taggable resource carries the Service and Environment tags

The root SHALL set the tags `Service = "greeter-http"` and `Environment = var.environment` once, as the AWS provider's `default_tags` from the local `default_tags`, so that every taggable resource of greeter-http carries both. `function_tags` and `api_tags` SHALL NOT hold either key. The shared root SHALL set no default tags.

#### Scenario: The default tags are Service and Environment

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** `local.default_tags` holds exactly `Service = "greeter-http"` and `Environment` equal to the file's environment, and neither key is in `function_tags` or `api_tags`

#### Scenario: The provider applies the default tags

- **WHEN** the root's `.tf` files are read
- **THEN** there is exactly one `provider "aws"` block, and it has exactly one `default_tags` block, whose `tags` is `local.default_tags`

#### Scenario: The shared root sets no default tags

- **WHEN** the `.tf` files of `infra/terraform/shared` are read
- **THEN** no `provider` block has a `default_tags` block
