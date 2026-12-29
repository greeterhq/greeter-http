# plan-policies Specification

## Purpose
Rego policies in policy/plan deny unsafe table, key, log group and IAM settings in a Terraform plan; conftest is installed after a SHA-256 check, and bin/tf-check verifies the policies.

## Requirements

### Requirement: Plan policies in policy/plan deny unsafe table, key, log group and IAM settings

`policy/plan/` SHALL hold conftest Rego policies, each with a
`<name>_test.rego` test. They SHALL deny a table without deletion protection,
point-in-time recovery or server-side encryption; a KMS key without rotation;
a log group without positive retention or a `kms_key_id`; an identity IAM
policy with an Allow of `NotAction` or `NotResource`, or with Resource `*` for
an action off the allowlist or `cloudwatch:PutMetricData` without a namespace
condition. Trust policies SHALL NOT be checked.

#### Scenario: Every policy has a unit test file

- **WHEN** the files under `policy/plan/` are listed, and `conftest verify --policy policy/plan` runs
- **THEN** every `.rego` file whose name does not end in `_test.rego` has a file `<name>_test.rego` in the same directory that holds at least one rule named `test_<something>`, the rule ids in the policies are exactly the ten `dynamodb-deletion-protection`, `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled`, `kms-key-rotation`, `log-group-retention`, `log-group-kms-key`, `iam-wildcard-resource`, `iam-not-action-or-resource`, `iam-admin-managed-policy` and `iam-broad-resource`, and the verify run exits 0

#### Scenario: A table with all three protections passes

- **WHEN** `conftest test --policy policy/plan --output json` reads a plan whose `module.counter.aws_dynamodb_table.this` has the action `no-op`, `deletion_protection_enabled` `true`, `point_in_time_recovery` `[{"enabled": true}]` and `server_side_encryption` `[{"enabled": true}]`, and in other runs the same with `"kms_key_arn": ""` and with `"kms_key_arn": "arn:aws:kms:eu-west-2:111111111111:key/example"` in the encryption block
- **THEN** every run exits 0 and reports no failure, because `kms_key_arn` is optional

#### Scenario: A table that lacks a protection is denied

- **WHEN** the same table is read with `deletion_protection_enabled` `false` or `null`, in other runs with `point_in_time_recovery` absent, `[]` or `[{"enabled": false}]`, and in others with `server_side_encryption` absent, `[]` or `[{"enabled": false}]`
- **THEN** each run exits 1 with exactly one failure, `dynamodb-deletion-protection: module.counter.aws_dynamodb_table.this`, `dynamodb-point-in-time-recovery: module.counter.aws_dynamodb_table.this` or `dynamodb-sse-enabled: module.counter.aws_dynamodb_table.this` respectively, and a table that breaks all three has exactly those three failures

#### Scenario: A key without rotation is denied

- **WHEN** a plan holds `module.kms_key.aws_kms_key.this` with `enable_key_rotation` `false`, in another run `null`, and in a third `true`
- **THEN** the first two runs exit 1 with exactly one failure, `kms-key-rotation: module.kms_key.aws_kms_key.this`, and the third exits 0

#### Scenario: A log group needs a positive retention and a key

- **WHEN** a plan holds `module.api.aws_cloudwatch_log_group.access` with `retention_in_days` `null`, in other runs `0` and `-1`, and in others `kms_key_id` `null` or `""`, and in one run `retention_in_days` `14` with `kms_key_id` `arn:aws:kms:eu-west-2:111111111111:key/example`
- **THEN** the runs with a retention that is not a positive number exit 1 with exactly `log-group-retention: module.api.aws_cloudwatch_log_group.access`, the runs without a key exit 1 with exactly `log-group-kms-key: module.api.aws_cloudwatch_log_group.access`, and the last run exits 0

#### Scenario: Resource star is allowed only for allowlisted actions

- **WHEN** a plan holds an Allow statement with Resource `"*"` and, in separate runs, a one-element or list `Action` of `s3:GetObject`, of `*`, of `["xray:PutSpans", "s3:GetObject"]`, and of `["xray:PutTraceSegments", "xray:PutSpans", "xray:PutSpansForIndexing"]`, with the policy held by `aws_iam_role_policy`, by `aws_iam_policy`, by `aws_iam_user_policy`, by `aws_iam_group_policy` and as `inline_policy` of `aws_iam_role`, with Resource also as the list `["arn:aws:s3:::example", "*"]`, and with `Effect` `allow` in lower case, `Effect` `Alow` and no `Effect` for `s3:GetObject` on Resource `"*"`
- **THEN** every run whose actions are not all on the allowlist exits 1 with exactly `iam-wildcard-resource: <address of the resource that holds the policy>`, the last run exits 0, an action is matched without regard to letter case (`XRAY:putspans` passes), a `Statement` that is one object and not a list is read the same way, a statement counts as an Allow unless its `Effect` is exactly `Deny`, so the three odd-`Effect` runs fail, a Deny statement with Resource `"*"` passes, and an Allow with a specific ARN passes for any action

#### Scenario: The allowlist holds exactly five actions

- **WHEN** a plan holds an Allow statement with Resource `"*"` for each of `xray:PutTraceSegments`, `xray:PutSpans`, `xray:PutSpansForIndexing` and `s3:ListAllMyBuckets`, in another run for `cloudwatch:PutMetricData` with the `Condition` `StringEquals` `cloudwatch:namespace` `CloudWatchSynthetics`, in another for `cloudwatch:PutMetricData` with no `Condition`, and in other runs for each of `xray:PutTelemetryRecords`, `s3:ListBucket`, `cloudwatch:PutMetricAlarm`, `logs:*` and `kms:*`
- **THEN** the first five runs exit 0 and the other six exit 1 with `iam-wildcard-resource`

#### Scenario: PutMetricData on Resource star needs a namespace condition

- **WHEN** a plan holds an Allow statement with Resource `"*"` and the Action `cloudwatch:PutMetricData`, `CLOUDWATCH:putmetricdata` or the list `["s3:ListAllMyBuckets", "cloudwatch:PutMetricData"]`, and, in separate runs, the `Condition` `StringEquals` `cloudwatch:namespace` with the value `CloudWatchSynthetics`, `Custom/App` or `["CloudWatchSynthetics", "Custom/App"]` (also with another key or another operator next to it), and, in other runs, no `Condition`, the value `""`, `[]`, `["Custom/App", ""]`, `["Custom/App", 5]` or `5`, the same value under `StringLike`, under `StringEqualsIgnoreCase`, or under `StringEquals` with another key such as `aws:RequestedRegion`, and a `Condition` that is a string, a list or `null`, with the policy held by `aws_iam_role_policy`, by `aws_iam_policy`, by `aws_iam_user_policy`, by `aws_iam_group_policy` and as `inline_policy` of `aws_iam_role`
- **THEN** every run with a passing value exits 0 with no failure, every other run exits 1 with exactly one failure, `iam-wildcard-resource: <address of the resource that holds the policy>`, no run raises an error, and no run checks which namespace the value names

#### Scenario: NotAction and NotResource in an Allow are denied

- **WHEN** a plan holds an identity policy with an Allow statement that has `NotAction`, in another run one that has `NotResource`, and in a third a Deny statement that has `NotAction`, each held by `aws_iam_role_policy`, `aws_iam_policy`, `aws_iam_user_policy`, `aws_iam_group_policy` and as `inline_policy` of `aws_iam_role`
- **THEN** the first two runs exit 1 with exactly one failure, `iam-not-action-or-resource: <address>`, however many statements break the rule, and the third exits 0

#### Scenario: Trust policies and other policies are not checked

- **WHEN** a plan holds an `aws_iam_role` whose `assume_role_policy` has `Principal` `*`, a statement with `NotAction` and Resource `"*"`, an `aws_kms_key` whose `policy` allows `kms:*` on Resource `"*"`, and an `aws_iam_role_policy_attachment` of `arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole`
- **THEN** the run exits 0 with no failure

#### Scenario: A deleted resource is not checked and every other action is

- **WHEN** a plan holds a log group that breaks a rule, with the actions `["delete"]` and `after` `null`, and in other runs with the actions `["no-op"]`, `["create"]`, `["update"]` and `["delete", "create"]` and a broken `after`
- **THEN** the first run exits 0 with no failure, and each other run exits 1 with the failure of the broken rule

### Requirement: AWS-managed admin policies are not attached to a role, user or group

`policy/plan/` SHALL deny, with the rule id `iam-admin-managed-policy`, an
`aws_iam_role_policy_attachment`, `aws_iam_user_policy_attachment`,
`aws_iam_group_policy_attachment` or `aws_iam_policy_attachment` whose known
`policy_arn` is exactly `arn:aws:iam::aws:policy/AdministratorAccess`,
`arn:aws:iam::aws:policy/PowerUserAccess` or
`arn:aws:iam::aws:policy/IAMFullAccess`. An unknown `policy_arn` SHALL pass.

#### Scenario: Each admin managed policy is denied on each attachment type

- **WHEN** a plan holds, in separate runs, each of the four attachment types with each of the three `policy_arn` values above, at an address such as `module.api.aws_iam_role_policy_attachment.managed["arn:aws:iam::aws:policy/AdministratorAccess"]`
- **THEN** each run exits 1 with exactly one failure, `iam-admin-managed-policy: <address>`

#### Scenario: Any other managed policy passes

- **WHEN** a plan holds attachments of `arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole`, `arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess`, `arn:aws:iam::aws:policy/ReadOnlyAccess`, `arn:aws:iam::aws:policy/AdministratorAccess-Amplify`, the customer-managed `arn:aws:iam::111111111111:policy/AdministratorAccess`, and one with `policy_arn` `null`
- **THEN** the run exits 0 with no failure, because the whole ARN must equal one of the three

#### Scenario: An unknown policy_arn passes and a delete is not checked

- **WHEN** a plan holds an attachment of `arn:aws:iam::aws:policy/AdministratorAccess` whose `policy_arn` is unknown after apply, one with the actions `["delete"]` and `after` `null`, and in other runs one with the actions `["no-op"]`, `["create"]`, `["update"]` and `["delete", "create"]` and that `policy_arn` known
- **THEN** the first two runs exit 0 with no failure, and each other run exits 1 with the failure `iam-admin-managed-policy: <address>`

### Requirement: A rule denies only a known value and names no value

A policy rule SHALL deny only a value that is known at plan time. A value that
is unknown after apply SHALL pass. Each denial message SHALL be exactly
`<rule-id>: <resource address>`, with no attribute value and no other text.

#### Scenario: An unknown value passes

- **WHEN** a plan holds a table whose `deletion_protection_enabled` is `null` and unknown, one whose `point_in_time_recovery` is unknown as a whole or whose `enabled` is unknown, one whose `server_side_encryption` is unknown as a whole or whose `enabled` is unknown, a key whose `enable_key_rotation` is unknown, a log group whose `retention_in_days` and `kms_key_id` are unknown, an `aws_iam_role_policy` whose `policy` is `null` and unknown, and an `aws_iam_role_policy_attachment` whose `policy_arn` is `null` and unknown, as `after_unknown` marks each
- **THEN** every run exits 0 with no failure

#### Scenario: A known bad value is denied next to an unknown one

- **WHEN** a plan holds a table with `deletion_protection_enabled` `false` and `point_in_time_recovery` unknown, and a log group with `retention_in_days` `0` and `kms_key_id` unknown
- **THEN** the failures are exactly `dynamodb-deletion-protection: <table address>` and `log-group-retention: <log group address>`

#### Scenario: A message holds the rule id and the address only

- **WHEN** a plan whose addresses include a key such as `module.api.aws_cloudwatch_log_group.this["a b"]`, and one address that holds a raw newline, an escape character and a non-ASCII letter, and whose attribute values hold marker strings (a tag, a policy `Sid`, an ARN), is read with every rule broken
- **THEN** each failure message equals exactly `<rule-id>: <address>` as the plan prints the address, except that each character outside printable ASCII is replaced by `?`, so no message holds a newline or an escape character, and no marker appears in the output of `conftest test`

### Requirement: bin/install-conftest installs conftest 0.71.1 after a checksum check

On Linux x86_64, `bin/install-conftest` SHALL download
`conftest_0.71.1_Linux_x86_64.tar.gz` from the GitHub release `v0.71.1`, check
its SHA-256, `c3f6b2a753bd56e377a1e51a95ae3e057f926f2e9139f7d5b5dfbbaf810f7985`,
before it unpacks it, and fail on a mismatch with a fixed `::error::` message.
On macOS it SHALL only check that `conftest` is on `PATH`.

#### Scenario: The script pins the version and the hash

- **WHEN** `bin/install-conftest` is read
- **THEN** it is executable, holds the version `0.71.1`, the archive name `conftest_0.71.1_Linux_x86_64.tar.gz`, the URL `https://github.com/open-policy-agent/conftest/releases/download/v0.71.1/conftest_0.71.1_Linux_x86_64.tar.gz` (written out or built from them) and the SHA-256 above, each once, runs `curl` with `--fail`, `--proto '=https'`, `--proto-redir '=https'`, `--max-time` and `--max-filesize`, reads no pinned value from the environment, and does not hold the word `latest`

#### Scenario: A matching archive is unpacked and put on PATH

- **WHEN** a copy of the script, with its pinned SHA-256 replaced by that of a fixture archive, runs with a stubbed `uname` that reports Linux and `x86_64`, a stubbed `curl` that writes the fixture archive (which holds an executable `conftest` and members named `other` and `curl`), `RUNNER_TEMP` and `GITHUB_PATH` set to temporary paths, and `$RUNNER_TEMP/conftest` already holding a stale `conftest` and a symlink named `extra`
- **THEN** it exits 0, `$RUNNER_TEMP/conftest` holds exactly one entry, a regular executable file `conftest` that comes from the archive, so the stale file, the symlink, `other` and `curl` are gone or never unpacked, the archive is removed, `$GITHUB_PATH` gets exactly the line `$RUNNER_TEMP/conftest`, and stdout and stderr are empty

#### Scenario: A mismatch fails before anything is unpacked

- **WHEN** the script runs as above with the pinned SHA-256 unchanged and a stubbed `curl` that writes the fixture archive
- **THEN** it exits 1, stdout is exactly `::error::the conftest archive does not match its pinned SHA-256`, no `conftest` file exists under `$RUNNER_TEMP/conftest`, the archive is removed, and `$GITHUB_PATH` is empty

#### Scenario: A failed download fails with a fixed message

- **WHEN** the script runs as above with a stubbed `curl` that exits 22 and writes nothing
- **THEN** it exits 1, stdout is exactly `::error::the conftest archive could not be downloaded`, and no checksum was computed

#### Scenario: On macOS it only checks that conftest is on PATH

- **WHEN** the script runs with a stubbed `uname` that reports Darwin, once with a `conftest` on `PATH` and once without
- **THEN** the first run exits 0 with no output, and the second exits 1 with stderr exactly `bin/install-conftest: conftest is not on PATH; run: brew install conftest`, and in both runs `curl` is not called and nothing is written under `RUNNER_TEMP` or to `GITHUB_PATH`

#### Scenario: An unsupported system or a missing runner variable fails

- **WHEN** the script runs with a stubbed `uname` that reports Linux and `aarch64`, with one that reports another system, and, on Linux x86_64, with `RUNNER_TEMP` or `GITHUB_PATH` unset
- **THEN** the first two runs exit 1 with stderr exactly `bin/install-conftest: only Linux x86_64 and macOS are supported`, the others exit 1 with stderr exactly `bin/install-conftest: RUNNER_TEMP and GITHUB_PATH must be set`, and `curl` is not called in any run

### Requirement: A broad Resource is denied for an action off the allowlist

`policy/plan/` SHALL deny, with the rule id `iam-broad-resource`, an Allow
statement of an identity policy, read from the five carriers of
`iam-wildcard-resource`, that has a broad Resource string and an Action off the
allowlist of four actions, or `cloudwatch:PutMetricData` without the namespace
condition. A Resource is broad when a wildcard (`*` or `?`)
replaces its service, the start of its resource part, or most of its ARN.
Exactly `*` is not broad here. One resource SHALL give one message.

#### Scenario: A broad Resource is denied for an action off the allowlist

- **WHEN** a plan holds an Allow statement with Action `s3:GetObject`, and in separate runs the Resource `**`, `?`, `arn:*`, `arn:aws:*`, `arn:aws:*:eu-west-2:111111111111:table/example`, `arn:aws:dyna*:eu-west-2:111111111111:table/example`, `arn:aws:s3:::*`, `arn:aws:s3:::*/x`, `arn:aws:sns:eu-west-2:111111111111:*`, `arn:aws:sqs:eu-west-2:111111111111:*`, `arn:aws:execute-api:eu-west-2:111111111111:*`, `arn:aws:dynamodb:eu-west-2:111111111111:table/*`, `arn:aws:lambda:eu-west-2:111111111111:function*`, `arn:aws:logs:eu-west-2:111111111111:log-group:*`, `arn:aws:logs:eu-west-2:111111111111:log-group:/*`, `arn:aws:kms:eu-west-2:111111111111:key/*`, `arn:aws:iam::111111111111:role/*` and `arn:aws:apigateway:eu-west-2::/apis/*`, with the policy held by `aws_iam_role_policy`, by `aws_iam_policy`, by `aws_iam_user_policy`, by `aws_iam_group_policy` and as `inline_policy` of `aws_iam_role`, in other runs with the Resource as a list of one broad and one named ARN, and with the Action as the list `["xray:PutSpans", "s3:GetObject"]`
- **THEN** each run exits 1 with exactly one failure, `iam-broad-resource: <address of the resource that holds the policy>`

#### Scenario: A statement counts as an Allow unless its Effect is exactly Deny

- **WHEN** a plan holds a statement with Action `s3:GetObject` and Resource `arn:aws:s3:::*` with `Effect` `allow` in lower case, in other runs with `Effect` `Alow` and with no `Effect`, in another with `Effect` `Deny`, and one whose `Statement` is one object and not a list
- **THEN** the runs with the three odd `Effect` values and the one-object run exit 1 with exactly `iam-broad-resource: <address>`, and the Deny run exits 0 with no failure

#### Scenario: A named Resource passes

- **WHEN** a plan holds an Allow statement with Action `s3:GetObject` and, in separate runs, the Resource `*`, `arn:aws:s3:::example-bucket`, `arn:aws:s3:::example-bucket/*`, `arn:aws:s3:::greeter-*`, `arn:aws:logs:eu-west-2:111111111111:log-group:/aws/lambda/cwsyn-*`, `arn:aws:dynamodb:eu-west-2:111111111111:table/example`, `arn:aws:dynamodb:eu-west-2:111111111111:table/example/index/*`, `arn:aws:apigateway:eu-west-2::/apis/abc123/*`, `arn:aws:sns:eu-west-2:111111111111:topic:*` and `arn:aws:kms:eu-west-2:111111111111:key/example`
- **THEN** no run has the failure `iam-broad-resource`, and the run with `*` has exactly the failure `iam-wildcard-resource: <address>`

#### Scenario: A wildcard only in the partition, region or account of a named resource passes

- **WHEN** a plan holds an Allow statement with Action `s3:GetObject` and, in separate runs, the Resource `arn:aws:dynamodb:*:*:table/example`, `arn:aws:dynamodb:eu-west-2:*:table/example` and `arn:*:s3:::example-bucket`
- **THEN** every run exits 0 with no failure, which is an accepted limit of the rule

#### Scenario: Only an action off the allowlist makes a broad Resource a denial

- **WHEN** a plan holds a statement with Resource `arn:*` and, in separate runs, the Action `xray:PutSpans`, each of the four allowlisted actions in one list, `cloudwatch:PutMetricData` with the `Condition` `StringEquals` `cloudwatch:namespace` `CloudWatchSynthetics`, `cloudwatch:PutMetricData` with no `Condition`, with the value `""`, with `["Custom/App", ""]` and with the same value under `StringLike`, a statement with `NotAction` and no `Action`, a statement with an `Action` that is a number, and the Resource `["*", "arn:*"]` with the Action `s3:GetObject`
- **THEN** the first three runs, the `NotAction` run and the number run have no `iam-broad-resource` failure, each of the four runs of `cloudwatch:PutMetricData` without a valid namespace condition exits 1 with exactly `iam-broad-resource: <address>`, and the last run exits 1 with exactly the two failures `iam-wildcard-resource: <address>` and `iam-broad-resource: <address>`

#### Scenario: One resource gives one message

- **WHEN** a plan holds one policy with two statements that each have a broad Resource and an Action off the allowlist, and one statement whose Resource is the list `["arn:*", "**", "arn:aws:s3:::*"]`
- **THEN** the run exits 1 with exactly one failure, `iam-broad-resource: <address>`, whose text holds no Resource and no Action

#### Scenario: The policies of the pinned modules pass

- **WHEN** a plan holds, as `aws_iam_role_policy` documents, the statements of the function policy and of the canary policy of `greeter-infra-modules` at commit `6377b585b18405b632073899bdedde424a66c958` (v0.2.0): `dynamodb:GetItem`, `dynamodb:PutItem` and `dynamodb:UpdateItem` on `arn:aws:dynamodb:eu-west-2:111111111111:table/example`, `kms:Decrypt` on `arn:aws:kms:eu-west-2:111111111111:key/example`, the three X-Ray actions on `*`, `s3:PutObject`, `s3:GetObject` and `s3:GetBucketLocation` on `arn:aws:s3:::example-bucket` and `arn:aws:s3:::example-bucket/*`, `s3:ListAllMyBuckets` alone on `*`, `cloudwatch:PutMetricData` alone on `*` with the `Condition` `StringEquals` `cloudwatch:namespace` `CloudWatchSynthetics`, `logs:CreateLogGroup`, `logs:CreateLogStream` and `logs:PutLogEvents` on `arn:aws:logs:eu-west-2:111111111111:log-group:/aws/lambda/cwsyn-*`, and `kms:GenerateDataKey` and `kms:Decrypt` on the key ARN
- **THEN** the run exits 0 with no failure

#### Scenario: Only a known document is judged

- **WHEN** a plan holds a broad Resource with `s3:GetObject` in an `aws_iam_role_policy` whose `policy` is unknown after apply, in one whose `policy` is not JSON, in one whose `Resource` is a number, in one whose Resource list is `[null, 5]`, in an `aws_iam_role` whose `assume_role_policy` holds it, in an `aws_kms_key` whose `policy` holds it, and in one with the actions `["delete"]` and `after` `null`
- **THEN** every run exits 0 with no failure and no error
