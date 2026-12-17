# Design

## Context

See proposal.md for why. Facts this design depends on:

- **Inventory.** `infra/terraform/inventory/greeter-http-stage.json` and
  `greeter-http-prod.json` have the same shape: `resources` (the 23
  CloudFormation resources) plus describe output per service (`function`,
  `function_tags`, `function_policy`, `api`, `routes`, `integrations`, `stage`,
  `kms_key`, `kms_policy`, `table`, `table_ttl`, `topic`,
  `topic_subscriptions`, `alarms`, `dashboard`, `log_groups`, `bucket`,
  `canary`, `roles`). Each environment has one route, one integration, two
  inline policies and two managed policy attachments on the function role, one
  inline policy on the canary role, and no topic subscription. Both tables have
  `DeletionProtectionEnabled: false`.
  `shared.json` (CD role, SLO report role, OIDC provider) is out of scope (see
  proposal Non-goals).
- **Modules.** greeter-infra-modules tag `v0.1.0` is commit
  `2ea83eaebbbd528d61875803761bb2b8db5983e8`. The four modules declare 33
  resources for this configuration. Their outputs are limited to names, ARNs
  and ids (for example `function_name`, `api_id`, `table_arn`, `key_arn`, the
  alarm names). `examples/greeter-http` in that repo shows the composition.
  It uses illustrative name suffixes, so its values are not copied.
- **Terraform test behaviour.** I checked this with Terraform 1.17.3 and a
  throwaway config in `/tmp`, using only `init -backend=false` and `test`:
  - With `mock_provider "aws"`, a plan that contains an import block fails with
    "Cannot import resources from mock providers. Use an `override_resource`
    block". It passes once every import target has an `override_resource`.
  - Test assertions cannot read resources inside a child module
    (`module.m.aws_sns_topic.t` gives "object with no attributes"). They can
    read root variables and module outputs.
- **Trace format.** The trace check reads RSpec `requirement:`/`scenario:`
  metadata and Cucumber tags only. It does not read `.tftest.hcl` files.
- **Test guard.** `bin/guard-test-edits` protects `spec/`, `features/` and
  `infra/terraform/<root>/tests/`.

## Goals / Non-Goals

**Goals:**
- A root whose first real plan per environment is 33 imports, no add, no
  destroy, and only the two allowed updates.
- Every check that can run without AWS runs in RSpec, Terraform tests or
  `bin/tf-check`.

**Non-Goals:**
- Asserting module-computed values (IAM policy documents, the KMS key policy,
  the dashboard body, alarm metric math) in Terraform tests. They are not
  reachable from a test (see Context). The plan gate on the real plan checks
  them.
- Running a plan against AWS from any automated check.

## Decisions

### D1. Root layout

`infra/terraform/greeter-http/` holds:

| File | Content |
| --- | --- |
| `versions.tf` | `required_version = "~> 1.17"`; aws `>= 6.0, < 7.0`; archive `>= 2.4, < 3.0`; `backend "s3" {}` |
| `providers.tf` | `provider "aws"` with `region = var.region` and `allowed_account_ids = [var.account_id]`. No `default_tags`, which would add tags to adopted resources. |
| `variables.tf` | One variable per tfvars value, each with a description and a type |
| `main.tf` | The four module blocks, sources pinned to the SHA |
| `imports.tf` | The 33 import blocks (D3) |
| `outputs.tf` | `api_endpoint`, `function_name`, `table_name` |
| `stage.tfvars`, `prod.tfvars` | Live values and import ids per environment |
| `backend/stage.hcl`, `backend/prod.hcl` | Partial backend config (requirement "State is kept in S3 with lock files") |
| `.terraform.lock.hcl` | aws and archive, `h1:` hashes for darwin_arm64 and linux_amd64 |
| `.tflint.hcl` | tflint with the terraform and aws rulesets |
| `tests/*.tftest.hcl` | Terraform tests (D6) |

`allowed_account_ids` makes Terraform refuse to plan with credentials for
another account. It changes no resource.

### D2. Module inputs come from tfvars, wiring from module outputs

Every value that differs per environment, or that the user named in the
requirement, is a root variable set in the tfvars and passed to the module
unchanged. ARNs and ids that one module produces for another
(`module.kms_key.key_arn`, `module.counter.table_arn`, `module.api.api_id`,
`module.api.api_endpoint`) are wired from outputs. SLO thresholds, periods and
the error budget keep the module defaults. Those defaults equal
`docs/slos.yaml` and the live alarms, and the plan gate checks them.

Alternative: pass every module input explicitly. Rejected. It adds about 15
variables whose values equal the defaults, with no extra check.

Input to inventory map. Paths are into `greeter-http-<environment>.json`.
"tftest" means a Terraform test asserts the variable against that path.
"gate" means only the plan gate on the real plan checks it.

| Module input | Root variable | Inventory source | Checked by |
| --- | --- | --- | --- |
| kms_key.region, api.region, observability.region | `region` | `kms_key.Arn` (region field) | tftest |
| kms_key.account_id, api.account_id, observability.account_id | `account_id` | `kms_key.AWSAccountId` | tftest |
| kms_key.description | `kms_key_description` | `kms_key.Description` | tftest |
| kms_key.tags | (none: `{}`) | `kms_tags` (empty) | tftest |
| counter.table_name | `table_name` | `table.TableName` | tftest |
| counter.ttl_attribute | `ttl_attribute` | `table_ttl.TimeToLiveDescription.AttributeName` | tftest |
| counter.deletion_protection_enabled | `table_deletion_protection` | `table.DeletionProtectionEnabled` (false) | tftest |
| counter.tags | (none: `{}`) | `table_tags` (empty) | tftest |
| api.function_name | `function_name` | `function.FunctionName` | tftest |
| api.role_name | `function_role_name` | `function.Role` (name part) | tftest |
| api.data_policy_name | `function_data_policy_name` | `roles.<function role>.inline_policies` (GreeterFunctionRolePolicy0, DynamoDB and KMS) | tftest |
| api.tracing_policy_name | `function_tracing_policy_name` | same (GreeterFunctionRolePolicy1, X-Ray) | tftest |
| api.api_name | `api_name` | `api.Name` | tftest |
| api.access_log_group_name | `access_log_group_name` | `stage.AccessLogSettings.DestinationArn` (name part) | tftest |
| api.statement_id | `permission_statement_id` | `function_policy.Statement[0].Sid` | tftest |
| api.handler | `handler` | `function.Handler` | tftest |
| api.runtime | `runtime` | `function.Runtime` | tftest |
| api.timeout | `function_timeout` | `function.Timeout` | tftest |
| api.memory_size | `function_memory_size` | `function.MemorySize` (256) | tftest |
| api.layers | `function_layers` | `function.Layers[].Arn` | tftest |
| api.environment_variables | `function_environment` | `function.Environment.Variables` | tftest |
| api.filename | `lambda_zip` | (none: allowed update) | gate |
| api.source_code_hash | `filebase64sha256(var.lambda_zip)` | (none: allowed update) | gate |
| api.kms_key_arn | `module.kms_key.key_arn` | `function.KMSKeyArn` = `kms_key.Arn` | gate |
| api.table_arn | `module.counter.table_arn` | `table.TableArn` | gate |
| api.managed_policy_arns | `function_managed_policy_arns` | `roles.<function role>.attached_policies[].PolicyArn` | tftest |
| api.retention_in_days | `log_retention_days` | `log_groups.*.group.retentionInDays` | tftest |
| api.routes | `routes` | `routes[].RouteKey` | tftest |
| api.throttle_burst | `throttle_burst` | `stage.DefaultRouteSettings.ThrottlingBurstLimit` | tftest |
| api.throttle_rate | `throttle_rate` | `stage.DefaultRouteSettings.ThrottlingRateLimit` | tftest |
| api.access_log_format | `access_log_format` | `stage.AccessLogSettings.Format` | tftest |
| api.tags | (none: `{}`) | `log_groups.*.tags` (only `aws:` tags) | tftest |
| api.function_tags | `function_tags` | `function_tags` and `roles.<function role>.role.Tags`, without `aws:` keys | tftest |
| api.api_tags | `api_tags` | `api.Tags` and `stage.Tags`, without `aws:` keys | tftest |
| observability.stack_name | `stack_name` | `stack` | tftest |
| observability.kms_key_arn | `module.kms_key.key_arn` | `topic.KmsMasterKeyId`, `bucket.encryption` | gate |
| observability.api_id | `module.api.api_id` | `api.ApiId` | gate |
| observability.api_endpoint | `module.api.api_endpoint` | `api.ApiEndpoint` | gate |
| observability.topic_name | `topic_name` | `topic.TopicArn` (name part) | tftest |
| observability.topic_display_name | `topic_display_name` | `topic.DisplayName` | tftest |
| observability.alarm_email | `alarm_email` (`""`) | `topic_subscriptions` (empty) | tftest |
| observability.*_alarm_name (7 metric, 2 composite) | one variable each | `alarms.MetricAlarms[].AlarmName`, `alarms.CompositeAlarms[].AlarmName` | tftest |
| observability.dashboard_name | `dashboard_name` | `resources[SloDashboard].PhysicalResourceId` | tftest |
| observability.bucket_name | `canary_bucket_name` | `bucket.name` | tftest |
| observability.canary_role_name | `canary_role_name` | `canary.ExecutionRoleArn` (name part) | tftest |
| observability.canary_name | `canary_name` | `canary.Name` | tftest |
| observability.schedule_expression | `canary_schedule` | `canary.Schedule.Expression` | tftest |
| observability.runtime_version | `canary_runtime_version` | `canary.RuntimeVersion` | tftest |
| observability.artifact_expiration_days | `canary_artifact_expiration_days` | `bucket.lifecycle.Rules[0].Expiration.Days` | tftest |
| observability thresholds, periods, error budget | (module defaults) | `alarms.MetricAlarms[].Threshold`, `.Period` | gate |

The tftest assertions read the inventory with
`jsondecode(file("${path.module}/../inventory/greeter-http-${var.environment}.json"))`,
so the tfvars and the tests never hold a second copy of a live value.

### D3. One explicit import block per resource, ids from variables

`imports.tf` has 33 `import` blocks, one per address, with no `for_each`. The
two policy attachments get one block each, so "exactly one import block per
resource" can be checked by reading the file. Every `id` is built only from
root variables. The ids that are not also names are their own variables:
`kms_key_id`, `api_id`, `integration_id`, `route_id` and `topic_arn`.

| # | Address | Inventory source | Import id |
| --- | --- | --- | --- |
| 1 | `module.kms_key.aws_kms_key.this` | `kms_key.KeyId` | key id |
| 2 | `module.counter.aws_dynamodb_table.this` | `table.TableName` | table name |
| 3 | `module.api.aws_iam_role.this` | `roles.<function role>` | role name |
| 4 | `module.api.aws_iam_role_policy.data` | `roles.<function role>.inline_policies.GreeterFunctionRolePolicy0` | `<role>:<policy>` |
| 5 | `module.api.aws_iam_role_policy.tracing` | `...GreeterFunctionRolePolicy1` | `<role>:<policy>` |
| 6 | `module.api.aws_iam_role_policy_attachment.managed["arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"]` | `attached_policies` | `<role>/<policy arn>` |
| 7 | `module.api.aws_iam_role_policy_attachment.managed["arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess"]` | `attached_policies` | `<role>/<policy arn>` |
| 8 | `module.api.aws_cloudwatch_log_group.function` | `log_groups["/aws/lambda/<function>"]` | log group name |
| 9 | `module.api.aws_lambda_function.this` | `function` | function name |
| 10 | `module.api.aws_cloudwatch_log_group.access` | `log_groups["/aws/apigateway/<stack>-access"]` | log group name |
| 11 | `module.api.aws_apigatewayv2_api.this` | `api.ApiId` | api id |
| 12 | `module.api.aws_apigatewayv2_integration.this["POST /greetings"]` | `integrations[0].IntegrationId` | `<api id>/<integration id>` |
| 13 | `module.api.aws_apigatewayv2_route.this["POST /greetings"]` | `routes[0].RouteId` | `<api id>/<route id>` |
| 14 | `module.api.aws_apigatewayv2_stage.default` | `stage.StageName` | `<api id>/$default` |
| 15 | `module.api.aws_lambda_permission.api` | `function_policy.Statement[0].Sid` | `<function>/<statement id>` |
| 16 | `module.observability.aws_sns_topic.paging` | `topic.TopicArn` | topic ARN |
| 17-23 | `module.observability.aws_cloudwatch_metric_alarm.{http_5xx, http_latency_p95, fast_burn_long, fast_burn_short, slow_burn_long, slow_burn_short, canary_success}` | `alarms.MetricAlarms[]` | alarm name |
| 24-25 | `module.observability.aws_cloudwatch_composite_alarm.{fast_burn_page, slow_burn_ticket}` | `alarms.CompositeAlarms[]` | alarm name |
| 26 | `module.observability.aws_cloudwatch_dashboard.slo` | `resources[SloDashboard]` | dashboard name |
| 27 | `module.observability.aws_s3_bucket.artifacts` | `bucket.name` | bucket name |
| 28 | `module.observability.aws_s3_bucket_server_side_encryption_configuration.artifacts` | `bucket.encryption` | bucket name |
| 29 | `module.observability.aws_s3_bucket_public_access_block.artifacts` | `bucket.public_access_block` | bucket name |
| 30 | `module.observability.aws_s3_bucket_lifecycle_configuration.artifacts` | `bucket.lifecycle` | bucket name |
| 31 | `module.observability.aws_iam_role.canary` | `roles.<canary role>` | role name |
| 32 | `module.observability.aws_iam_role_policy.canary` | `roles.<canary role>.inline_policies.canary-permissions` | `<role>:canary-permissions` |
| 33 | `module.observability.aws_synthetics_canary.health` | `canary.Name` | canary name |

`module.observability.aws_sns_topic_subscription.email` has `count = 0`
because `alarm_email = ""`, so it is neither planned nor imported.

Inventory entries that are not imported, and why:

| Entry | Reason |
| --- | --- |
| `bucket.ownership` (BucketOwnerEnforced) | The S3 default for new buckets. No module manages it, and leaving it unmanaged changes nothing. |
| `bucket.versioning` (empty) | Versioning was never enabled. There is nothing to adopt. |
| `bucket.policy` (empty) | The bucket has no policy. |
| `topic.Policy` | The default topic access policy, an attribute of the topic. `aws_sns_topic` reads it. |
| `canary.EngineArn`, `canary.Code.SourceLocationArn` | The Lambda function and layer that Synthetics creates and deletes for the canary (`ProvisionedResourceCleanup: AUTOMATIC`). Synthetics owns them, not the stack. |

Alternative for ownership controls: a root-level
`aws_s3_bucket_ownership_controls` with its own import. Rejected. It would be
the only resource outside the modules, and it adopts a default that nothing
changes.

### D4. Terraform tests: one file per scenario, overrides for every import target

Each scenario checked by a Terraform test has its own file, named by its
scenario slug, in `infra/terraform/greeter-http/tests/`. Every file declares
`mock_provider "aws"` and `mock_provider "archive"`, plus one
`override_resource` per import target with the computed values the modules
read (ARNs, ids, `api_endpoint`). Every `run` uses `command = plan`. The test
sets `lambda_zip` to the small fixture file `tests/fixtures/lambda-package.txt`.
`filebase64sha256` hashes any file, and `.gitignore` ignores `*.zip` (S12), so
a `.zip` fixture would never be committed.

The files are:
- `each-tfvars-file-selects-one-environment.tftest.hcl`
- `physical-names-match-the-inventory.tftest.hcl`
- `function-configuration-matches-the-inventory.tftest.hcl`
- `logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl`
- `tags-match-the-inventory.tftest.hcl`
- `no-alarm-email-is-subscribed.tftest.hcl`

Each file is run once per environment with
`terraform test -var-file=<env>.tfvars -filter=tests/<file>`.

### D5. Traceability of Terraform tests through RSpec

Every scenario maps to exactly one RSpec example or Cucumber scenario. For a
scenario checked by a Terraform test, `spec/infra/terraform_tests_spec.rb` has
one example with the requirement and scenario tags. It runs
`terraform init -backend=false` once, then that file's `terraform test` for
`stage.tfvars` and `prod.tfvars`, and expects exit 0 for both. These examples
carry the metadata `terraform: true`. `spec/spec_helper.rb` excludes them
unless `GREETER_TERRAFORM_TESTS=1`, so the default suite, the Stop hook and
the Functional CI job need no Terraform. The "Terraform" CI job runs them with
that variable set and writes their trace to `tmp/repo-trace-terraform.json`.

Alternative: install Terraform in the Functional job and run them there.
Rejected for now. Every RSpec run would need module and provider downloads.
See Open Questions for the published trace.

The other scenarios are checked by RSpec directly:
- the static file checks of the root, imports, CI and docs;
- the bin scripts, with stubbed SDK clients, a stubbed `gh` and stubbed tools.

### D6. Plan gate semantics (`bin/tf-plan-check`)

`bin/tf-plan-check` reads `resource_changes` from `terraform show -json`.
Entries with `mode: "data"` are ignored, so the canary's `archive_file` read
does not count.

| Entry | Counts as |
| --- | --- |
| `change.importing` present | import (in addition to its action) |
| `actions == ["create"]` | add |
| `actions == ["delete"]` | destroy |
| `actions` with both `create` and `delete` | replace: add and destroy, always a failure, reported with `replace_paths` |
| `actions == ["update"]` | change |
| `["no-op"]`, `["read"]` | nothing |

For an update, the changed attributes are the top-level keys whose `after`
value is known and differs from `before`.

Allowed updates, matched by resource type. Every changed key must be on its
type's list, and a key with an exact value passes only with that before and
after value:

| Type | Attribute | Allowed change | Why |
| --- | --- | --- | --- |
| `aws_lambda_function` | `source_code_hash`, `filename` | any | the package upload (D7); AWS does not return the stored hash |
| `aws_lambda_function` | `publish` | null to `false` | a Terraform-only argument that import leaves null |
| `aws_synthetics_canary` | `zip_file` | any | the module packages the canary script itself |
| `aws_synthetics_canary` | `delete_lambda` | null to `false` | a Terraform-only argument that import leaves null |
| `aws_synthetics_canary` | `start_canary` | null to `true` | a Terraform-only argument that import leaves null |
| `aws_synthetics_canary` | `run_config` | `before[0]` and `after[0]` differ only in `environment_variables`, from `{}` to exactly `{"GREETER_BASE_URL" = X}`, where X is `change.before.api_endpoint` of the plan's `aws_apigatewayv2_api` | GetCanary does not return environment variables, so import reads them as empty; the module sets the live API endpoint again |
| `aws_apigatewayv2_api` | `version` | `"1.0"` to null | the OpenAPI `info.version` that SAM set, which module v0.1.0 cannot set |

Any other value of these attributes fails: for example `publish = true`,
`start_canary = false`, a different `GREETER_BASE_URL`, a second environment
variable, a `run_config` that also changes `timeout_in_seconds`, or `version`
going to anything but null from `"1.0"`.

For the allowed types, attributes known only after apply (in `after_unknown`)
are computed attributes that the allowed change makes the provider
recalculate, such as `last_modified` after a code upload. They are ignored.

An update to any other resource type fails, even when every difference is
known only after apply. The failure line names the known differences, plus
each attribute known only after apply followed by `(known after apply)`.

Exit codes: 0 pass, 1 gate failure, 2 unreadable input. The summary goes to
stdout. Each failure is one line on stderr: `<address>: <action> <attr>, <attr>`.

### D7. Lambda package (`bin/package-lambda`)

Steps:
1. Validate the tag against `\Av\d+\.\d+\.\d+\z`.
2. Download both assets into a temporary directory with
   `gh release download <tag> --repo greeterhq/greeter-http --pattern ...`,
   the same call CD makes.
3. Verify the tarball with SHA-256 against the `.sha256` file.
4. Extract the tarball. Require `greeter-http-<tag>/.aws-sam/build/GreeterFunction/`:
   ci.yml builds the tarball with `tar -C dist greeter-http-<tag>`, so every file
   sits under that top folder, as cd.yml deploys it.
5. Zip that directory's contents (paths relative to it) into `out.zip` with
   `zip -r -X`. The file is written to a temporary name and renamed, so a
   failure leaves no `out.zip`.

The script calls `gh`, `tar` and `zip` with argument arrays, never through a
shell string. It never calls `bundle`, `sam` or `gem`.

### D8. Data check (`bin/data-snapshot`, `bin/data-compare`)

`data-snapshot` takes an injected `Aws::DynamoDB::Client`, built in the
script's entry point with the default credential chain. It writes:

```json
{ "table": "...", "taken_at": "<UTC ISO 8601>", "item_count": 1042,
  "sample": { "<sha256 of PK>": 7 } }
```

- **Counter item count** (`item_count`): a paginated Scan with `Select: COUNT`
  filtered to `SK = COUNTER`, summing `Count`. Synthetic counters are included,
  because no counter is ever deleted. Idempotency items are left out: they
  expire by TTL, so counting them could make `data-compare` report a drop that
  is not data loss.
- **Sample:** a paginated Scan with `ProjectionExpression` PK, SK and `count`,
  filtered to `SK = COUNTER` and not `begins_with(PK, "synthetic#")`. The
  script hashes each PK and keeps the 20 smallest hashes. The sample is the
  same on every run of an unchanged table.
- **Privacy:** guests are stored and printed only as SHA-256 hashes, following
  the rule that guest names appear only hashed.

`data-compare` reads two snapshot files. It exits 1 when the after counter item
count is lower, or when a before-sampled hash is missing from the after sample or
has a different count. It prints one line per difference. It exits 2 on
unreadable input.

### D9. Availability watch (`bin/availability-watch`)

Every 5 seconds the watch sends `POST <base-url>/greetings` with the body
`{"name": ` (malformed), a fresh `Idempotency-Key` and
`X-Greeter-Synthetic: true`. A malformed body is rejected with 400 before
storage, so a probe writes nothing. Timeouts are 3 seconds to open and 3 to
read. Each probe appends `<UTC ISO 8601> <status|error> <version|->` to
`out.txt`.

- **Longest gap:** the longest interval with no ok response, measured between
  consecutive ok probes and including the time from the start to the first ok
  and from the last ok to the end.
- **Shutdown:** SIGINT and the deadline both stop the loop, print the summary
  and exit 0.
- **Injected dependencies:** the clock, the sleeper and the HTTP client, so
  the specs run in milliseconds.

### D10. Local checks and CI

`bin/tf-check` runs, in `infra/terraform/greeter-http`:
1. `terraform fmt -check -recursive`
2. `terraform init -backend=false -lockfile=readonly`
3. `terraform validate`
4. `tflint --init` and `tflint`
5. `checkov -d . --framework terraform --quiet`, root only. The modules are
   scanned in their own repo.
6. `terraform test` once per tfvars file.

It prints the name of each step and stops at the first failure.

The "Terraform" job in `ci.yml`:
- has `permissions: contents: read` and no environment, secret or AWS
  credentials;
- checks out with `persist-credentials: false`;
- installs Terraform, tflint and checkov with actions pinned by SHA (a version
  comment on each) and a pinned checkov version;
- runs `bin/tf-check`, then
  `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with
  `REPO_TRACE_PATH=tmp/repo-trace-terraform.json`.

## Security considerations

| ID | Severity | Finding | Disposition |
| --- | --- | --- | --- |
| S1 | Medium | `bin/availability-watch` sends synthetic traffic to prod during the prod cutover. The Wave 1 checklist (`.kiro/steering/security-review.md`) says new tooling "must never target prod (ZAP, k6, acceptance)". | Decided: the watch may probe prod during the prod cutover only: a malformed request that writes nothing, every 5 seconds, with X-Greeter-Synthetic: true, for at most 3600 seconds. The runbook names this as the one exception to the rule that tooling never targets prod. |
| S2 | Low | The Terraform state holds the function's environment variables and every resource id. | The state bucket is encrypted (`encrypt = true`) and the environment variables hold no secret. Access to the bucket is set up outside this change. |
| S3 | Low | The script arguments (tag, table name, base URL, file paths) reach `gh`, the SDK and HTTP. | The tag is validated by pattern, the base URL must be https, and external commands get argument arrays. |
| S4 | Low | Data snapshots could expose guest names. | Only SHA-256 hashes of keys are stored or printed (D8). |
| S5 | Info | `allowed_account_ids` stops a plan or apply with credentials for another account. | Kept (D1). |
| S6 | Medium | Error leakage. `terraform show -json` output holds `before` and `after` values for every resource: the function's environment variables, ids and, if one were ever set, the sensitive `alarm_email`. A gate that prints values when naming a change would copy them to terminals and CI logs. | Needs code: task 4.1. The gate prints addresses, actions and attribute names only, never a value from `before`, `after` or their `_sensitive` maps. The one exception is the planned `source_code_hash` (S10), a public hash. Scenario "Gate output holds no attribute values". |
| S7 | Medium | Input reflection and log injection. `bin/availability-watch` writes the response's `x-greeter-version` to `out.txt` and the terminal. A wrong or intercepted endpoint could return a header with control characters or terminal escape sequences. | Needs code: task 4.4. Only a value matching `\A\d+\.\d+\.\d+\z` of at most 32 characters is written. Anything else is recorded as `invalid` and the probe counts as failed. Scenario "A hostile version header is not written raw". `bin/tf-plan-check` writes resource addresses from the plan; it replaces any non-printable character in them with `?` (task 4.1). |
| S8 | Medium | Secrets on disk. `.gitignore` ignores `/tmp/` and `*.zip` but not `.terraform/`, `*.tfstate`, `*.tfstate.*` or `*.tfplan`. A plan or state file written in the root during a cutover could be committed with the environment variables and ids in it. | Needs code: task 2.5 (ignore entries) and task 6.2 (the runbook keeps plans, plan JSON, zips, snapshots and logs under `tmp/` and deletes the plans after each environment). Scenarios "Local Terraform files stay out of git" and "Cutover files stay out of git and are removed". |
| S9 | Medium | The state bucket is created with the AWS CLI outside Terraform, so nothing in this repo checks its settings. A state bucket without versioning cannot recover a corrupted state, and one without TLS enforcement or a public access block exposes S2's contents. | Needs code (docs): task 6.2. The runbook checks versioning, the public access block, default encryption and a TLS-only bucket policy before the first `terraform init`, and stops if one is missing. The user runs the AWS commands. Scenario "The runbook checks the state bucket before first use". |
| S10 | Low | A saved plan keeps the planned `source_code_hash`, but `terraform apply` uploads whatever file is at `lambda_zip` when it runs. A zip changed between plan and apply would deploy code the gate never saw. | Needs code: tasks 4.1 and 4.2. `bin/package-lambda` prints the zip's base64 SHA-256 and `bin/tf-plan-check` prints the planned `source_code_hash`. The runbook compares them, and compares the zip again right before apply. Scenarios "The package hash is printed" and "The planned package hash is printed". |
| S11 | Low | Supply chain of the checks. The modules are pinned by commit and the providers by lock-file hashes, but tflint downloads its aws ruleset plugin and CI installs Terraform, tflint and checkov at whatever version the config names. | Needs code: tasks 2.3 and 5.1. `.tflint.hcl` pins the aws ruleset `version` (greeter-infra-modules pins `0.50.0`). The CI job pins Terraform at an exact `1.17.<patch>` version, tflint at an exact version and checkov at an exact version, with actions pinned by SHA. Scenario "Tool versions are pinned". |
| S12 | Info | `.gitignore` ignores `*.zip`, so the planned Terraform test fixture `tests/fixtures/lambda.zip` would never be committed and CI would fail. This is a correctness issue found during the review. | Fixed in the plan: the fixture is `tests/fixtures/lambda-package.txt` (D4, task 1.3). |
| S13 | Low | Least privilege. Adoption keeps the live wildcard grants unchanged: `kms:*` for the account root in the key policy, the X-Ray statement on `*` (ADR 0003), and `CanaryRole` `s3:ListAllMyBuckets` and `cloudwatch:PutMetricData` on `*`. The aws-adapters rule asks for no `*`. Changing them here would be an update that the gate rejects. | No code in this change. Narrowing them needs a module change and belongs to a later card. |
| S14 | Low | Release integrity. `bin/package-lambda` checks the tarball against a `.sha256` from the same release. That detects corruption, not a tampered release. The release job publishes no build attestation. | No code in this change. CD trusts releases the same way. Attestation would be a change to the release job. |
| S15 | Info | The "Terraform" job runs module and provider code fetched at init on pull requests. | Accepted: the job has `contents: read` only, no secrets, no AWS credentials and `persist-credentials: false`, and `ci.yml` has no `pull_request_target` trigger. |

Checklist items with no finding:
- **Handler:** this change does not touch the HTTP handler, so the OWASP API
  Top 10 review of it is unchanged.
- **Telemetry:** no signal changes. The availability watch's probes are
  malformed, carry `X-Greeter-Synthetic: true` and log no name.
- **greeter-core:** the `Gemfile` and lockfile do not change, so there is no
  dependency-confusion exposure.
- **Tokens and event payloads:** no new token or secret. The scripts use the
  operator's own `gh` login and AWS credentials. The new job takes no event
  payload into a script.

## Risks / Trade-offs

- [The first real plan shows an update the module cannot avoid, for example
  the bucket lifecycle filter (live `Prefix: ""` against the module's
  `filter {}`) or canary run settings the module does not set] → The gate
  fails and names it. The runbook stops before apply. A fix needs a new module
  release, which the rules make a stop point for this change.
- [Real prod traffic during the window raises a sampled guest's count] →
  `data-compare` fails and names the hash. The runbook tells the operator to
  check the function logs for a real greeting to that guest before treating
  it as data loss.
- [A new guest whose key hashes below the current sample enters the sample]
  → `data-compare` reports the displaced guest as missing. The runbook
  explains this case.
- [Overriding 33 resources in each Terraform test file is long] → Accepted.
  Terraform has no shared override file for tests.
- [Module-computed values (policies, dashboard, alarm math) are checked only
  by the plan gate] → The gate runs on both environments before any apply.

## Migration Plan

The runbook gives the detail. These rules hold for every step:
- Every command runs from the repo root. Terraform always runs as
  `terraform -chdir=infra/terraform/greeter-http ...`.
- Every file the cutover writes is under the repo's `tmp/` and is passed to
  Terraform as an absolute `$PWD` path:
  - `tmp/lambda-<tag>.zip`
  - `tmp/<env>.tfplan`
  - `tmp/plan-<env>.json`
  - `tmp/<env>-before.json`
  - `tmp/<env>-after.json`
  - `tmp/<env>-watch.txt`
- No plan file is ever written in `infra/terraform/greeter-http`.

In the commands below, `TF` stands for
`terraform -chdir=infra/terraform/greeter-http`. `<tag>` is the release the
environment runs now (its `x-greeter-version`), so the apply uploads the same
code.

0. **Rehearsal (before any stack deletion).** Do this for stage and for prod
   while both stacks still exist, and never apply it:
   - `bin/package-lambda <tag> "$PWD/tmp/lambda-<tag>.zip"`
   - `TF init -reconfigure -backend-config=backend/<env>.hcl`
   - `TF plan -var-file=<env>.tfvars -var "lambda_zip=$PWD/tmp/lambda-<tag>.zip" -out="$PWD/tmp/<env>.tfplan"`
   - `TF show -json "$PWD/tmp/<env>.tfplan" > "$PWD/tmp/plan-<env>.json"`
   - `bin/tf-plan-check "$PWD/tmp/plan-<env>.json"`

   Then delete `tmp/<env>.tfplan` and `tmp/plan-<env>.json`. A failing gate
   here stops the cutover before anything has changed.

Then, per environment, stage first:

1. Disable `cd.yml`. This is done once, before stage (`retain-stack-resources` S3).
2. `bin/package-lambda <tag> "$PWD/tmp/lambda-<tag>.zip"`.
3. `bin/data-snapshot <table> "$PWD/tmp/<env>-before.json"`.
4. Start `bin/availability-watch <url> 3600 "$PWD/tmp/<env>-watch.txt"`.
5. The user deletes the stack. Check: `DELETE_COMPLETE`, and every inventory
   resource still exists.
6. Plan and gate:
   - `TF init -reconfigure -backend-config=backend/<env>.hcl`
   - `TF plan -var-file=<env>.tfvars -var "lambda_zip=$PWD/tmp/lambda-<tag>.zip" -out="$PWD/tmp/<env>.tfplan"`
   - `TF show -json "$PWD/tmp/<env>.tfplan" > "$PWD/tmp/plan-<env>.json"`
   - `bin/tf-plan-check "$PWD/tmp/plan-<env>.json"`
7. `TF apply "$PWD/tmp/<env>.tfplan"`, then a second plan with the same
   `-var-file`, `lambda_zip` and `-out="$PWD/tmp/<env>.tfplan"` that must show
   no changes.
8. `bin/data-snapshot <table> "$PWD/tmp/<env>-after.json"` and
   `bin/data-compare "$PWD/tmp/<env>-before.json" "$PWD/tmp/<env>-after.json"`.
   Then stop the watch and read its summary.
9. Delete `tmp/<env>.tfplan` and `tmp/plan-<env>.json`.

Before step 5, stopping changes nothing. After step 5 and before step 7, the
resources keep serving with no owner. The way back is to fix the root and
plan again, or to re-adopt into CloudFormation with a resource import. The
runbook describes both.

## Open Questions

None.
