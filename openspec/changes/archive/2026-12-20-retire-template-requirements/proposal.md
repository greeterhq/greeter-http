# Proposal

## Why

Wave 2 Card 7, change 3a of the SAM removal (remove-sam, 3b, follows it).
Stage and prod are managed by `infra/terraform/greeter-http`, v0.5.34 is
deployed with Terraform and the CloudFormation stacks are deleted, yet main-spec
requirements are still verified against `infra/template.yaml`, which deploys
nothing. Some describe behaviour this repo still owns and must now be checked
against the Terraform root; the rest describe resources that
greeter-infra-modules v0.1.0 builds and tests. Until they are moved or
removed, `infra/template.yaml` cannot be deleted.

## What Changes

- The behaviour this repo still owns is checked against the Terraform root:
  - the function's `GREETER_STACK_NAME` comes from the root's `stack_name`
    (a new requirement replaces the template one);
  - the root gives the function the ADOT collector layer and points it at
    `collector.yaml` and `localhost:4318` (the `collector.yaml` check itself is
    unchanged);
  - the root reads `docs/slos.yaml` and passes the observability module its SLO
    inputs: `error_budget` (one minus the availability objective, rounded to
    six decimal places), `fast_burn_rate`, `slow_burn_rate`, the four
    `*_period` inputs (window minutes times 60) and
    `latency_p95_threshold_ms`. A Terraform test checks each value against the
    file and against the module default, so the plan shows no alarm change
    (a new requirement replaces the template one).
- `infra/terraform/greeter-http/main.tf` gains the locals that read
  `docs/slos.yaml` and passes the eight inputs to `module.observability`. No
  other root file changes.
- Requirements owned by greeter-infra-modules v0.1.0 and its tests are
  removed: the function role's X-Ray statement and the four slo-alerting
  requirements (burn-rate alarms, composite alarms, the latency alarm and the
  dashboard).
- Deleted: `bin/iam-check`, its CI step "IAM least-privilege gate", and the
  specs that read `infra/template.yaml` only for moved or removed requirements
  (tasks.md lists each file and its reason). The untagged S1 block "the
  backstop alarms stay in place" of `spec/slo/security_hardening_spec.rb` moves
  to an untagged Terraform test of the root.
- The header comment of `docs/slos.yaml` (comment only) and the SLO paragraph
  of `docs/observability.md` point at the Terraform root and its test.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `request-telemetry`: REMOVED "The function role gains only the X-Ray write
  statement"; REMOVED "The function is told its stack name" and ADDED "The
  root tells the function its stack name"; MODIFIED "The collector listens on
  localhost only" with a scenario for the root.
- `slo-alerting`: REMOVED all four requirements.
- `slo-definitions`: REMOVED "The template's alarm thresholds match
  docs/slos.yaml" and ADDED "The root's SLO alarm inputs match
  docs/slos.yaml".

Ten requirement deltas: 7 REMOVED, 1 MODIFIED, 2 ADDED.

## Non-goals

- Deleting `infra/template.yaml`, `infra/rollback.sh`, `env.json.example`,
  cfn-lint or any SAM text in the docs, and changing `bin/security-scan`.
  These belong to remove-sam (3b), as do the stack-retention requirement and
  its test, the repository variable `STAGE_STACK_NAME` and the runbook section
  "Remove SAM".
- Fixing `perf/cloudwatch_init_duration.rb` (issue #66) or adding the check
  for SAM mentions; both are in remove-sam.
- Changing any key or value of `docs/slos.yaml`, or any SLO, alarm or
  dashboard in AWS.
- Changing greeter-infra-modules. Its modules are read at v0.1.0
  (`2ea83ea`), unchanged.
- Cutting a release. No command in this change reaches AWS.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change). greeter-infra-modules is read at v0.1.0 and not
  changed.
- Changed: `infra/terraform/greeter-http/main.tf`, `.github/workflows/ci.yml`
  (security job and header comment), `docs/slos.yaml` (header comment),
  `docs/observability.md`, and the specs and Terraform tests listed in
  tasks.md.
- Deleted: `bin/iam-check` and the specs listed in tasks.md.
- AWS: nothing changes with this change. The root change reaches AWS with
  release v0.5.35, after remove-sam, whose plan must show only the function
  update (design.md D7).
- `.talismanrc` keeps its entry for `bin/iam-check`; the user removes it
  (design.md, Risks).
