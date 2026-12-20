# Design

## Context

See proposal.md for why. Facts this design depends on, all checked without
AWS:

- **The root** `infra/terraform/greeter-http` composes the four
  greeter-infra-modules v0.1.0 modules (`2ea83ea`). Every value comes from
  `<environment>.tfvars`, recorded from the inventory, except `lambda_zip`,
  `release_tag` and `root_ref`. `module.observability` gets no SLO input
  today, so its defaults apply: `error_budget` 0.001, `fast_burn_rate` 14.4,
  `slow_burn_rate` 6, `fast_burn_long_period` 3600, `fast_burn_short_period`
  300, `slow_burn_long_period` 21600, `slow_burn_short_period` 1800 and
  `latency_p95_threshold_ms` 300. The module computes each burn-rate threshold
  as rate times budget. Evaluation periods are literals in the module: 1 on the
  four window alarms, 5 on the 5xx and latency alarms (period 60).
- **The live alarms agree with those defaults.** Both inventories record
  thresholds 0.0144 and 0.006, periods 3600, 300, 21600 and 1800, and the
  latency alarm at 300 with period 60 and 5 evaluation periods.
- **`docs/slos.yaml`** holds the availability `objective` 0.999, the alarms
  `fast-burn` (`burn_rate` 14.4, windows 60 and 5 minutes) and `slow-burn`
  (6, 360 and 30 minutes), and the `latency_p95` alarm's `threshold_ms` 300. It
  holds no error budget and no period in seconds. The removed slo-definitions
  requirement already defined the expected threshold as burn rate times one
  minus the objective, and the expected period as the window in seconds.
- **What a Terraform test of the root can read.** A scratch run (copy of the
  root under `/tmp`, mock provider, `command = plan`, no AWS credentials)
  showed:
  - an assertion on `module.observability.aws_cloudwatch_metric_alarm.<name>`
    fails with "This object does not have an attribute named
    aws_cloudwatch_metric_alarm": from the root, a module shows only its
    outputs. The observability module's outputs are the topic ARN, the canary
    name, the dashboard name and the nine alarm names;
  - root variables, root locals and `yamldecode(file("../../../docs/slos.yaml"))`
    can all be read in an assertion.
- **Terraform numbers are high-precision binary floats, not decimals.**
  In `terraform console`, `1 - 0.999 == 0.001` and
  `14.4 * (1 - 0.999) == 14.4 * 0.001` are both `false` (the difference is
  near 1e-154). `tonumber(format("%.6f", 1 - 0.999)) == 0.001` is `true`, and
  so is the product with 14.4.
- **Both tfvars files** set `function_layers` to the single ADOT layer
  `arn:aws:lambda:eu-west-2:901920570463:layer:aws-otel-collector-amd64-ver-0-156-0:4`
  and `function_environment` with `GREETER_STACK_NAME` =
  `greeter-http-<environment>`, `OPENTELEMETRY_COLLECTOR_CONFIG_URI` =
  `/var/task/collector.yaml`, `OTEL_SERVICE_NAME` = `greeter-http` and
  `OTEL_EXPORTER_OTLP_ENDPOINT` = `http://localhost:4318`, equal to the
  inventory. `main.tf` passes `var.function_environment` as the module's
  `environment_variables`.
- **The live function role** has the inline data and tracing policies and two
  managed policies, `AWSLambdaBasicExecutionRole` and `AWSXrayWriteOnlyAccess`
  (`function_managed_policy_arns`). The removed X-Ray requirement ("no managed
  policy") described the template, not the live role.
- **The trace check** (`spec/support/repo_trace/check.rb`) exempts a main-spec
  requirement from needing a tagged test only when an active change lists it
  under REMOVED. It knows the headings of ADDED and MODIFIED sections, and
  MODIFIED scenarios add to the main-spec requirement. Terraform tests are
  traced through one tagged RSpec example each in
  `spec/infra/terraform_tests_spec.rb`, which runs the file for both tfvars
  files when `GREETER_TERRAFORM_TESTS=1`.
- **OpenSpec 1.14.1** refuses a MODIFIED block that drops a scenario, which is
  why the stack-name requirement is REMOVED and ADDED rather than MODIFIED.
  It also refuses to archive a change that removes a capability's last
  requirement unless `.openspec.yaml` sets `retire_capabilities: true`. This
  change removes all four slo-alerting requirements, so the flag is set. An
  archive of a scratch copy of `openspec/` retired `slo-alerting` and left all
  22 remaining specs valid under `--strict`.

## Goals / Non-Goals

**Goals:**
- Every requirement this change keeps or adds is tested only against the
  Terraform root, `collector.yaml` or `docs/slos.yaml`, never against
  `infra/template.yaml`.
- The root's SLO inputs come from `docs/slos.yaml`, and the next plan shows no
  alarm or dashboard change.

**Non-Goals:**
- Checking alarm resources inside the module (D1).
- Anything remove-sam does (proposal.md, Non-goals).

## Decisions

### D1. Tests read root variables, root locals and module outputs only

Every new Terraform test asserts on root variables (tfvars), root locals or
module outputs, because a root test cannot read a module's resources (Context).

Alternatives: asserting on the planned alarm resources (not possible from the
root); a plan JSON checked by RSpec (needs `terraform plan` with a backend,
which reaches AWS); new threshold outputs in the observability module (a
change to greeter-infra-modules and a new `ref`, out of scope).

### D2. The root reads `docs/slos.yaml` into locals

`main.tf` gets one `locals` block:

- `slos`: the SLOs of
  `yamldecode(file("${path.module}/../../../docs/slos.yaml"))`, keyed by
  `name`;
- `slo_alarms`: the availability SLO's `alarms`, keyed by `name`
  (`fast-burn`, `slow-burn`);
- `slo_alarm_inputs`: a map with the eight inputs:
  - `error_budget` = `tonumber(format("%.6f", 1 - local.slos.availability.objective))` (D3);
  - `fast_burn_rate` and `slow_burn_rate` = the two alarms' `burn_rate`;
  - `fast_burn_long_period`, `fast_burn_short_period`,
    `slow_burn_long_period`, `slow_burn_short_period` = the alarm's
    `long_window_minutes` or `short_window_minutes` times 60;
  - `latency_p95_threshold_ms` = `local.slos.latency_p95.alarm.threshold_ms`.

`module.observability` sets each of the eight inputs to
`local.slo_alarm_inputs.<input>`. It sets no `http_5xx_threshold`: that value
is not in `docs/slos.yaml` and keeps the module default 0.05. Lookups are by
name, not by list position, so reordering the file changes nothing; a missing
key fails the plan, which fails closed. No key is added to `docs/slos.yaml`.

The `main.tf` header comment says the SLO inputs come from `docs/slos.yaml`.
`variables.tf` is unchanged.

Alternative: the eight values as tfvars. That writes the numbers twice more
and still needs a check against the file.

### D3. The budget is rounded to six decimal places

`tonumber(format("%.6f", 1 - objective))` turns `1 - 0.999` into exactly
`0.001`, the module default, so neither the budget nor either burn-rate
threshold changes (Context). Six decimal places represent any budget down to
0.000001, which covers objectives up to 99.9999%. A stricter objective would
need more places, and would also make the default-equality test fail (D4),
so it cannot pass unnoticed.

### D4. Each input is checked twice

Two Terraform tests of the root check `local.slo_alarm_inputs` for both tfvars
files:

- `each-slo-input-is-derived-from-docs-slos-yaml.tftest.hcl` computes each
  expected value in the assertion from its own
  `yamldecode(file("../../../docs/slos.yaml"))`, not from the root's locals,
  so the test does not repeat the code it checks;
- `each-slo-input-equals-the-module-default.tftest.hcl` compares each value
  with the literal default (0.001, 14.4, 6, 3600, 300, 21600, 1800, 300).

One assertion per input, each `error_message` naming the input (and, in the
default test, its default). A static RSpec example in
`spec/infra/terraform_root_spec.rb` checks that the `observability` block sets
the eight inputs from `local.slo_alarm_inputs` and sets no
`http_5xx_threshold`, because no Terraform test can see a module's inputs.

The default test makes any SLO change in `docs/slos.yaml` fail until the test
is changed on purpose: that is the "no alarm change" guard, and a real SLO
change is a reviewed test change. Evaluation periods and the API alarms'
period are module literals, owned by greeter-infra-modules v0.1.0 and its
tests (`burn-rate-alarms-page-through-composite-alarms.tftest.hcl`,
`api-alarms-notify-the-paging-topic.tftest.hcl`), and are not checked here.

### D5. Stack name and collector are checked on the root's variables

- `the-root-sets-the-stack-name.tftest.hcl` asserts
  `lookup(var.function_environment, "GREETER_STACK_NAME", "")` equals
  `var.stack_name`, `"greeter-http-${var.environment}"` and the inventory
  function's value.
- `the-root-points-the-function-at-the-collector.tftest.hcl` asserts
  `var.function_layers` is exactly the ADOT layer and the three collector
  variables, read with `lookup(..., "")`.

`lookup` with a default makes a missing key an assertion failure, not an
index error. Both describe behaviour the root already has, so they pass when
written. Each is shown able to fail by one run with a breaking `-var` override
(tasks.md 1.2, 1.3).

The `collector.yaml` example moves unchanged from
`spec/infra/template_telemetry_spec.rb` to `spec/infra/collector_config_spec.rb`,
because the rest of that file tests the removed X-Ray requirement.

### D6. The backstop-alarm check moves to the root

The untagged S1 block of `spec/slo/security_hardening_spec.rb` ("the backstop
alarms stay in place") read `Http5xxAlarm`, `HttpLatencyP95Alarm` and
`CanarySuccessAlarm` from the template. It becomes the untagged
`backstop-alarms-stay-in-place.tftest.hcl`: for both tfvars files the module
outputs `http_5xx_alarm_name`, `http_latency_p95_alarm_name` and
`canary_success_alarm_name` are non-empty and equal the root's
`*_alarm_name` variables. It is run by `bin/tf-check` and by one untagged
example in `spec/infra/terraform_tests_spec.rb`. Module outputs carry names
only, so the old check of `AlarmActions` is not reproduced here. The module's
tests check the paging-topic actions of all three:
`api-alarms-notify-the-paging-topic.tftest.hcl` for the 5xx and latency
alarms, and `health-canary-runs-the-packaged-script-on-a-schedule.tftest.hcl`
for the canary alarm. The S1 block's `template` `let` goes with it;
the S3, S4 and S5 blocks stay.

### D7. Release, CD and drift

3a needs no release. It changes nothing in AWS on merge, and no workflow
applies on a push to main.

The root change reaches AWS with release v0.5.35, cut after remove-sam. Its CD
plan gate (`bin/tf-plan-check --release`, in the job summary of
`deploy-stage` and `deploy-prod`) must show only the function update,
`import 0, add 0, change 1, destroy 0`, with no alarm or dashboard change
(D3, D4).

The root reads `docs/slos.yaml` through `path.module`, so every job that plans
the root needs the file at the same commit as the root:

- `cd.yml` `deploy-stage`, `restore-stage` and `deploy-prod` check out the
  release commit in full at `release/` (no sparse checkout), so
  `release/docs/slos.yaml` is there;
- `drift.yml` checks out the applied `root_ref` in full at `release/`; until
  v0.5.35 is applied, that root does not read the file;
- the CI "Terraform" job runs `bin/tf-check` on a full checkout.

Only the `zap` job uses a sparse checkout, and it does not run Terraform.

### D8. What 3a deletes

- `bin/iam-check` and the security job's step "IAM least-privilege gate": it
  checked only `infra/template.yaml` for the removed X-Ray requirement.
- The specs that read `infra/template.yaml` only for moved or removed
  requirements, listed with reasons in tasks.md group 1.
- Kept in 3a: `infra/template.yaml`, cfn-lint, `bin/security-scan`,
  `spec/infra/template_retention_spec.rb` and the stack-retention spec. The
  stack-retention REMOVED moves to remove-sam, which deletes the template it
  describes.

### D9. Stack-name repository variables

No workflow reads `STAGE_STACK_NAME`; `cd.yml` reads no stack-name variable,
and `spec/workflows/cd_terraform_deploy_spec.rb` checks it. remove-sam deletes
the variable, with the `gh` command in its runbook section.

`PROD_STACK_NAME` stays: `slo-report.yml` passes it to `bin/slo-report` as
`SLO_STACK_NAME`, the `Stack` dimension of the request metrics the report
counts. It is the stack name `greeter-http-prod`, which is still the `Stack`
value the function emits (`GREETER_STACK_NAME`), not a CloudFormation lookup.

### D10. remove-sam after 3a

remove-sam has 5 requirement deltas: stack-retention REMOVED "Every template
resource is retained"; dependency-scanning MODIFIED "CI fails on a known
advisory", "A failed advisory database update is reported" and "Every action
is pinned to a commit SHA"; and the ADDED check for SAM mentions.

## Risks / Trade-offs

- [A change to an SLO in `docs/slos.yaml` now changes the alarms at the next
  release] → The default-equality test fails first (D4), so the change needs a
  reviewed test edit, and the release's plan gate shows the alarm change.
- [The derived and default tests could agree with each other but not with
  what the module receives] → The static RSpec example checks that the module
  block passes exactly `local.slo_alarm_inputs.<input>` (D4).
- [`docs/slos.yaml` is missing from a checkout that plans the root] → The
  plan fails at `file()`, before any change; every job that plans the root
  checks out in full (D7).
- [The stack-name and collector tests are green when written] → Each is shown
  able to fail with one `-var` override (D5).
- [The backstop alarms' actions are no longer checked in this repo] → The
  module's tests check them for all three alarms (D6).
- [`slo-alerting` disappears from `openspec/specs/` at archive] →
  `retire_capabilities: true` is set on purpose (Context); git history keeps
  the spec.
- Stale text left for remove-sam or the user, not changed here:
  `.talismanrc` still lists `bin/iam-check` (the user removes it);
  `docs/adr/0003-telemetry-port-and-backends.md` mentions `bin/iam-check`
  (an accepted ADR, kept as written); the template's comment on
  `bin/iam-check`; and the Purpose of `openspec/specs/slo-definitions/spec.md`,
  which names the CloudFormation template.
- [References to `slo-alerting` after archive deletes its spec] →
  `git grep -n "slo-alerting" -- . ':!openspec'` has one hit,
  `spec/slo/template_alerting_spec.rb:7` (a header comment naming the
  capability). Task 1.7 deletes that file, so nothing outside `openspec/` names
  the capability afterwards. Inside `openspec/`, only archived changes and this
  change name it; archived changes are history and stay as written.
- [greeter-docs reads the capability list from main] → greeter-docs
  (`lib/greeter_docs/adapters/git_spec_source.rb`, at its `96cb4ab`) reads
  every `openspec/specs/**/spec.md` of greeter-http main, takes the capability
  from the directory name and groups the repo page by it; it does not read
  `openspec/changes/`. Removing `slo-alerting` at archive removes that
  capability's section and its four requirements from the page; nothing in
  greeter-docs names `slo-alerting`. Its build fails when a main-spec
  requirement has no passed result in the CI or prod smoke trace
  (`Domain::CoverageRule`, `build.rb`). So if 3a's implementation reaches main
  before its archive, the seven REMOVED requirements are still in the main
  specs with their tests deleted, and greeter-docs fails until the archive
  merges. The ADDED requirements are not read until archive, so their results
  are not judged before then. The repo's export, the
  `greeterhq.repo-trace.v1` file, carries only requirement and scenario slugs,
  statuses and locations, no capability, so it does not change shape. Whether
  the archive goes in the same pull request as the implementation is the
  user's decision (Workflow follow-up in tasks.md).

## Security considerations

Review against `.kiro/steering/security-review.md`. 3a changes no handler, no
runtime code, no workflow trigger, no token and no IAM policy; it changes one
Terraform root file, one CI step, tests and docs.

| # | Area | Finding | Severity | Resolution |
| --- | --- | --- | --- | --- |
| S1 | IAM scope | Deleting `bin/iam-check` removes the only check in this repo that the function role stays least-privilege. The live role's inline policies are built and tested by `lambda-http-api` v0.1.0, which also rejects managed policies named `AdministratorAccess*`, `PowerUserAccess*` or `*FullAccess`, but it accepts other broad ones (for example `SecretsManagerReadWrite`). In this repo, `function_managed_policy_arns` is checked only against the inventory, which a pull request can edit alongside the tfvars. CD cannot apply a role change (`bin/tf-plan-check --release` passes only the function update), but a local apply could. | Low | Code: an untagged hardening test pins the role's managed policies to exactly `AWSLambdaBasicExecutionRole` and `AWSXrayWriteOnlyAccess` in both tfvars files (tasks.md 1.9). |
| S2 | Integrity of an infrastructure input | `docs/slos.yaml` becomes an input of the Terraform root: an edit under `docs/` can now change alarm thresholds and periods, for example to stop paging. The repo has no CODEOWNERS file. | Low | No code. The default-equality test fails on any change (D4) and sits behind the test guard; the release gate rejects any alarm change; drift detection reports a local apply. |
| S3 | Input handling at plan time | `yamldecode` of `docs/slos.yaml`: a missing file, missing key or non-numeric value fails the plan at `file()`, `tonumber()` or the module's typed input before any change, so it fails closed. Lookups are by name, so reordering cannot select another SLO. The file is read through `path.module` from the same reviewed commit as the root: in CD the release commit, which `resolve` requires to be on main; in drift the applied `root_ref` (D7). | None | No code. |
| S4 | Error leakage | The new test messages carry SLO numbers, physical names and the inventory values, all already committed. No new test, local or output may reference `alarm_email`, the only sensitive variable. | None | No code; a constraint in tasks.md. |
| S5 | Alarm coverage | The S1 backstop check moves from template resources to module outputs, which carry names only; the paging-topic actions of the three alarms are checked by the module's tests (D6). | None | No code. |
| S6 | Supply chain | No new action, gem, module or provider. The module source stays at commit `2ea83ea`; `Gemfile` and `Gemfile.lock` are unchanged, so dependency confusion on greeter-core does not apply. Already there and out of scope: the security job installs cfn-lint and checkov with an unpinned `pipx install`; remove-sam removes cfn-lint, and the checkov install stays unpinned. | None for 3a | No code in 3a. |
| S7 | Test-guard bypass | 3a deletes 15 files under `spec/` (6 specs and support files, 9 fixtures) and one test block, all under the guard. Each deletion is tied to a REMOVED requirement or moved test in tasks.md 1.3, 1.7 and 1.8, and the trace check still requires a tagged test for every kept or added requirement. | None | No code. |
| S8 | OWASP API Top 10, input reflection, log injection, telemetry, synthetic traffic, tokens, event payloads | The handler, `openapi.yaml`, telemetry, workflows' triggers and dispatch payloads are not changed. No new tooling sends traffic to a deployed environment. | N/A | No code. |

## Migration Plan

1. Merge. Nothing changes in AWS, and no release is cut (D7).
2. remove-sam follows. Release v0.5.35, after it, carries the root change; its
   plan gate must show only the function update.

Rollback: revert the merge. Before v0.5.35, nothing was applied.
