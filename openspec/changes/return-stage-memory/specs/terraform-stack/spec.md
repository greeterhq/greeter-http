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
- **THEN** the function tags are `lambda:createdBy = SAM`, the API tags are `httpapi:createdBy = SAM`, the shared tags are empty and no provider default tags are set

#### Scenario: No alarm email is subscribed

- **WHEN** each tfvars file is planned under the mock provider
- **THEN** `alarm_email` is `""` and the environment's inventory lists no topic subscription
