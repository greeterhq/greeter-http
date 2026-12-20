# Tasks

No task runs a command that reaches AWS. The agent may run only `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`,
tflint, checkov and `bin/tf-check`, never `sam`, `gh` or a Terraform command
against a backend. Writing or deleting files under `spec/` and
`infra/terraform/greeter-http/tests/` needs the user to open the test guard
first. Every new tagged test carries `requirement:` and `scenario:` RSpec
metadata with the slugs of its OpenSpec requirement and scenario, one test per
scenario; each new Terraform test starts with `# Requirement:` and
`# Scenario:` comment lines, as the existing ones do, and is traced through one
example in `spec/infra/terraform_tests_spec.rb`. Every new Terraform test
copies the `mock_provider`, `variables` and `override_resource` blocks of
`function-configuration-matches-the-inventory.tftest.hcl` and uses
`command = plan`. No new test, local or output references `alarm_email`
(design.md, Security considerations S4). No release and no user step belongs
to 3a (design.md D7).

## 1. Red tests

Files written: `infra/terraform/greeter-http/tests/the-root-sets-the-stack-name.tftest.hcl`,
`infra/terraform/greeter-http/tests/the-root-points-the-function-at-the-collector.tftest.hcl`,
`infra/terraform/greeter-http/tests/each-slo-input-is-derived-from-docs-slos-yaml.tftest.hcl`,
`infra/terraform/greeter-http/tests/each-slo-input-equals-the-module-default.tftest.hcl`,
`infra/terraform/greeter-http/tests/backstop-alarms-stay-in-place.tftest.hcl` (untagged),
`infra/terraform/greeter-http/tests/the-function-role-keeps-its-two-managed-policies.tftest.hcl` (untagged),
`spec/infra/collector_config_spec.rb`, and new examples in
`spec/infra/terraform_tests_spec.rb` and `spec/infra/terraform_root_spec.rb`.
Files changed: `spec/slo/security_hardening_spec.rb`.
Files deleted: listed in 1.7 with their reasons.

- [x] 1.1 Write `the-root-sets-the-stack-name.tftest.hcl` (request-telemetry "The root tells the function its stack name", scenario "The root sets the stack name") as design.md D5 describes: `lookup(var.function_environment, "GREETER_STACK_NAME", "")` equals `var.stack_name`, `"greeter-http-${var.environment}"` and the inventory function's `Environment.Variables.GREETER_STACK_NAME`, one assertion each. Add the example `requirement: 'the-root-tells-the-function-its-stack-name', scenario: 'the-root-sets-the-stack-name'` to `spec/infra/terraform_tests_spec.rb`. The root already sets the value, so verify that the file passes for both tfvars files, then that `terraform test -var-file=stage.tfvars -var 'function_environment={}' -filter=tests/the-root-sets-the-stack-name.tftest.hcl` fails on those assertions.
- [x] 1.2 Write `the-root-points-the-function-at-the-collector.tftest.hcl` (request-telemetry "The collector listens on localhost only", scenario "The root points the function at the collector"): `var.function_layers` equals exactly `["arn:aws:lambda:eu-west-2:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4"]`, and `lookup(var.function_environment, ..., "")` gives `/var/task/collector.yaml` for `OPENTELEMETRY_COLLECTOR_CONFIG_URI`, `greeter-http` for `OTEL_SERVICE_NAME` and `http://localhost:4318` for `OTEL_EXPORTER_OTLP_ENDPOINT`. Add the example `requirement: 'the-collector-listens-on-localhost-only', scenario: 'the-root-points-the-function-at-the-collector'` to `spec/infra/terraform_tests_spec.rb`. Verify that the file passes for both tfvars files, then that the same run with `-var 'function_layers=[]'` fails on the layer assertion.
- [x] 1.3 Move the `collector.yaml` example of `spec/infra/template_telemetry_spec.rb` (scenario "Collector configuration") unchanged, with its tags, to the new `spec/infra/collector_config_spec.rb`, and delete `spec/infra/template_telemetry_spec.rb`: its other three examples test the REMOVED "The function role gains only the X-Ray write statement" against `infra/template.yaml`. Verify `bundle exec rspec spec/infra/collector_config_spec.rb` passes.
- [x] 1.4 Write `each-slo-input-is-derived-from-docs-slos-yaml.tftest.hcl` (slo-definitions "The root's SLO alarm inputs match docs/slos.yaml", scenario "Each SLO input is derived from docs/slos.yaml") as design.md D4 describes: one assertion per input on `local.slo_alarm_inputs`, each expected value computed in the assertion from `yamldecode(file("../../../docs/slos.yaml"))`, looked up by SLO and alarm name (`availability`, `fast-burn`, `slow-burn`, `latency_p95`), with `error_budget` as `tonumber(format("%.6f", 1 - objective))` and each period as window minutes times 60, and each `error_message` naming the input. Add the example `requirement: 'the-root-s-slo-alarm-inputs-match-docs-slos-yaml', scenario: 'each-slo-input-is-derived-from-docs-slos-yaml'` to `spec/infra/terraform_tests_spec.rb`. Verify that `terraform test -var-file=stage.tfvars -filter=tests/each-slo-input-is-derived-from-docs-slos-yaml.tftest.hcl` fails with "Reference to undeclared local value" for `local.slo_alarm_inputs`.
- [x] 1.5 Write `each-slo-input-equals-the-module-default.tftest.hcl` (same requirement, scenario "Each SLO input equals the module default"): one assertion per input against the literal default (`error_budget` 0.001, `fast_burn_rate` 14.4, `slow_burn_rate` 6, `fast_burn_long_period` 3600, `fast_burn_short_period` 300, `slow_burn_long_period` 21600, `slow_burn_short_period` 1800, `latency_p95_threshold_ms` 300), each `error_message` naming the input and its default. Add the example `requirement: 'the-root-s-slo-alarm-inputs-match-docs-slos-yaml', scenario: 'each-slo-input-equals-the-module-default'` to `spec/infra/terraform_tests_spec.rb`. Verify that it fails with "Reference to undeclared local value".
- [x] 1.6 Add to `spec/infra/terraform_root_spec.rb` the example `requirement: 'the-root-s-slo-alarm-inputs-match-docs-slos-yaml', scenario: 'the-root-passes-the-slo-inputs-to-the-observability-module'`, using the spec's `blocks` and `attribute` helpers: the `module "observability"` block sets each of the eight inputs to exactly `local.slo_alarm_inputs.<input>`, and sets no `http_5xx_threshold`. Verify that it fails with an expectation failure naming the first missing input.
- [x] 1.7 Delete these files, each because it reads `infra/template.yaml` only for a requirement this change removes, and check each reason here before deleting:
  - `spec/bin/iam_check_spec.rb`: tests `bin/iam-check` (deleted in 2.3) for the REMOVED "The function role gains only the X-Ray write statement";
  - `spec/infra/template_stack_spec.rb`: tests the REMOVED "The function is told its stack name"; replaced by 1.1;
  - `spec/slo/template_alerting_spec.rb`: tests the four REMOVED slo-alerting requirements, now owned by greeter-infra-modules v0.1.0 and its tests;
  - `spec/slo/template_slo_check_spec.rb`, `spec/support/slo_check.rb` and the fixtures `spec/fixtures/slo/template-latency-parameter.yaml`, `template-latency-ref.yaml`, `template-missing-alarm.yaml`, `template-no-stack.yaml`, `template-ok.yaml`, `template-wrong-burn.yaml`, `template-wrong-latency.yaml`, `template-wrong-period.yaml` and `slos-threshold-ms.yaml`: test the REMOVED "The template's alarm thresholds match docs/slos.yaml"; replaced by 1.4 to 1.6.

  Keep `spec/fixtures/slo/slos.yaml` (read by `spec/slo/slo_export_spec.rb` and `spec/application/build_slo_report_spec.rb`) and `spec/infra/template_retention_spec.rb` (stack-retention moves to remove-sam). Verify `git grep -n "slo_check\|SloCheck\|template-ok\|slos-threshold-ms" -- spec bin` finds nothing.
- [x] 1.8 Move the S1 block of `spec/slo/security_hardening_spec.rb` ("the backstop alarms stay in place") to the root, as design.md D6 describes. Write the untagged `backstop-alarms-stay-in-place.tftest.hcl` with no `# Requirement:` line and a header comment saying it is the add-slos hardening check S1, moved from `spec/slo/security_hardening_spec.rb`: `module.observability.http_5xx_alarm_name`, `http_latency_p95_alarm_name` and `canary_success_alarm_name` are non-empty and equal `var.http_5xx_alarm_name`, `var.http_latency_p95_alarm_name` and `var.canary_success_alarm_name`. Add one untagged example that runs it to `spec/infra/terraform_tests_spec.rb`. Then delete the S1 `describe` block and the `template` `let` from `spec/slo/security_hardening_spec.rb`, and change its header comment to list S3, S4 and S5 only. Verify that the new file passes for both tfvars files and `bundle exec rspec spec/slo/security_hardening_spec.rb` passes.
- [x] 1.9 Security finding S1 (design.md, Security considerations): write the untagged `the-function-role-keeps-its-two-managed-policies.tftest.hcl`, with no `# Requirement:` line and a header comment saying it replaces the least-privilege intent of the deleted `bin/iam-check` for the managed policies: `sort(var.function_managed_policy_arns)` equals exactly `["arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess", "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"]`, compared with literals and not with the inventory, with an `error_message` that says a new managed policy needs a reviewed change to this test. Add one untagged example that runs it to `spec/infra/terraform_tests_spec.rb`. Verify that it passes for both tfvars files, then that `terraform test -var-file=stage.tfvars -var 'function_managed_policy_arns=["arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole","arn:aws:iam::aws:policy/AWSXrayWriteOnlyAccess","arn:aws:iam::aws:policy/SecretsManagerReadWrite"]' -filter=tests/the-function-role-keeps-its-two-managed-policies.tftest.hcl` fails on that assertion.
- [x] 1.10 Run `terraform fmt -check -recursive` in `infra/terraform/greeter-http` and `bundle exec rubocop spec/`, and verify no finding. Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify that the only failures are 1.4, 1.5 (undeclared local) and 1.6 (expectation failure). The trace-check example of `spec/trace_check_spec.rb` must pass.

## 2. The root reads docs/slos.yaml, and bin/iam-check goes

- [x] 2.1 Add the `locals` block of design.md D2 to `infra/terraform/greeter-http/main.tf` (`slos`, `slo_alarms`, `slo_alarm_inputs`, the file read through `"${path.module}/../../../docs/slos.yaml"`), set the eight inputs of `module.observability` to `local.slo_alarm_inputs.<input>`, and update the `main.tf` header comment to say the SLO inputs come from `docs/slos.yaml`. Change no other root file. Verify `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb spec/infra/terraform_root_spec.rb` passes.
- [x] 2.2 Run `bin/tf-check` without AWS credentials and verify it exits 0, including tflint and checkov on the service root with no new finding.
- [x] 2.3 Delete `bin/iam-check`. In `.github/workflows/ci.yml`, delete the security job's step "IAM least-privilege gate" and take `iam-check` out of the header comment's `security` line and of the security section comment; change no other step. Verify `git grep -n "iam-check" -- .github bin spec` finds nothing, and `bundle exec rspec spec/workflows` passes.

## 3. Docs

- [x] 3.1 Rewrite lines 1 to 4 of the header comment of `docs/slos.yaml` (comment only, no key or value change) to say that the Terraform root `infra/terraform/greeter-http` reads this file and passes the SLO inputs to the observability module, that `each-slo-input-is-derived-from-docs-slos-yaml.tftest.hcl` and `each-slo-input-equals-the-module-default.tftest.hcl` check them, that `perf/k6/slos.json` is generated by `bin/slo-export`, and that `$STACK` stands for the stack name an alarm lives in or a report is run for (the root's `stack_name`, `greeter-http-<environment>`), with no mention of CloudFormation. Verify `sed -n 1,4p docs/slos.yaml | grep -c CloudFormation` prints `0`, and `git diff -U0 docs/slos.yaml` changes only `#` lines. Verify `bin/slo-export --stdout` still equals `perf/k6/slos.json` and `bundle exec rspec spec/slo` passes.
- [x] 3.2 Replace the first sentence of the paragraph after the SLO table in `docs/observability.md` ("The template holds the numbers as literals … `spec/slo` fails when the two disagree.") with: the Terraform root reads `docs/slos.yaml` and passes the error budget, burn rates, window periods and latency threshold to the observability module, and a Terraform test of the root fails when a passed value differs from the file or from the module default. Keep the k6 sentence. Verify `bundle exec rspec spec/docs` passes.

## 4. Verify and docs

`sam validate` from the project's task rules is not run: the user does not
allow `sam`, and `infra/template.yaml` is unchanged in 3a.

- [x] 4.1 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset and no AWS credentials, and verify 0 failures.
- [x] 4.2 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [x] 4.3 Run `bundle exec rubocop` and verify no offenses.
- [x] 4.4 Run `bin/tf-check` without AWS credentials and verify exit 0.
- [x] 4.5 Run `git grep -ln "infra/template.yaml" -- spec features` and verify it lists only `spec/infra/template_retention_spec.rb`.
- [x] 4.6 Run `openspec validate retire-template-requirements --strict` and `openspec validate --all --strict`, and verify both pass.

## Workflow follow-up

- Archive the change after review. `.openspec.yaml` sets
  `retire_capabilities: true`, so archive deletes `openspec/specs/slo-alerting/spec.md`
  (design.md, Context).
- Until the archive is on main, greeter-docs fails its build on the seven
  REMOVED requirements, whose tests 3a deletes (design.md, Risks). The user
  decides whether the archive goes in the same pull request as the
  implementation or right after it.
- remove-sam (3b) follows, then release v0.5.35 (design.md D7, D10).
