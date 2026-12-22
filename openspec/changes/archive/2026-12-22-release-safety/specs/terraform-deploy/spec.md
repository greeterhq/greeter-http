## MODIFIED Requirements

### Requirement: Release mode of the plan gate allows only release-safe changes

`bin/tf-plan-check --release` SHALL pass an `aws_lambda_function` update only when each known change is to `source_code_hash`, `filename` or a computed attribute and each unknown one is computed, and the table update that is exactly `deletion_protection_enabled` `false` to `true`. Any other change SHALL exit 1; a function line ends `: settings change only through apply on merge (runbook)`. It SHALL print no plan value. CD SHALL show its output in the job summary and apply only after exit 0.

#### Scenario: A code release passes and is listed

- **WHEN** the gate reads a plan whose only change updates the function's `source_code_hash` and `filename`
- **THEN** it exits 0, prints `plan-check: import 0, add 0, change 1, destroy 0`, and prints the function's address with `update`, `filename` and `source_code_hash`

#### Scenario: Unknown computed attributes of a code update pass

- **WHEN** the plan updates the function's `source_code_hash` and `filename` and marks `arn`, `invoke_arn`, `last_modified`, `qualified_arn`, `qualified_invoke_arn`, `response_streaming_invoke_arn`, `signing_job_arn`, `signing_profile_version_arn`, `source_code_size`, `version` and `code_sha256` as known after apply
- **THEN** it exits 0 and lists the function with `update`, `filename` and `source_code_hash`

#### Scenario: A known change of a computed attribute passes

- **WHEN** the plan updates the function's `source_code_hash`, `filename`, `source_code_size` and `code_sha256` with known values
- **THEN** it exits 0 and lists the function with `update` and those four attribute names

#### Scenario: Turning deletion protection on passes

- **WHEN** the plan's only change updates the table's `deletion_protection_enabled` from `false` to `true`
- **THEN** it exits 0 and lists the table with `update deletion_protection_enabled`

#### Scenario: A change the CD role can't apply fails

- **WHEN** the plan also updates an alarm's `threshold` and creates an `aws_sns_topic_subscription`
- **THEN** it exits 1, and stderr has one line per resource naming its address, its action and attribute names, and the hint `apply from main first (runbook)`

#### Scenario: A delete, replace or import fails

- **WHEN** the plan deletes a resource, replaces a resource, or imports a resource
- **THEN** it exits 1 and names each such resource with `delete`, `replace` and the attributes that force it, or `import`

#### Scenario: A function setting change fails

- **WHEN** the plan updates the function's `source_code_hash` together with `memory_size`, `timeout`, `environment` or `layers`
- **THEN** it exits 1, and the function's stderr line holds its address, `update` and the names of those settings but not `source_code_hash`, and ends with `: settings change only through apply on merge (runbook)`

#### Scenario: An unknown function setting fails

- **WHEN** the plan marks the function's `layers` as known after apply
- **THEN** it exits 1 and the function's stderr line names `layers (known after apply)` and ends with `: settings change only through apply on merge (runbook)`

#### Scenario: A function role change fails

- **WHEN** the plan updates the `aws_lambda_function`'s `role`
- **THEN** it exits 1 and names the function with `role`, and the line ends with `: settings change only through apply on merge (runbook)`

#### Scenario: Any other table change fails

- **WHEN** the plan updates the table's `deletion_protection_enabled` from `true` to `false`, or any other table attribute such as `billing_mode`
- **THEN** it exits 1 and names the table with the attribute

#### Scenario: The gate prints no plan value

- **WHEN** the plan changes an environment variable and an alarm description whose values are marker strings
- **THEN** no marker string appears on stdout or stderr

#### Scenario: CD writes the gate's output to the job summary before applying

- **WHEN** the deploy and restore jobs of `.github/workflows/cd.yml` are read
- **THEN** the step that runs `bin/tf-plan-check --release` appends its output to `$GITHUB_STEP_SUMMARY` with `pipefail` set, has no `continue-on-error`, and comes before the apply step
