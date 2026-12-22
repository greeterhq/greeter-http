## Why

Change `measure-memory-size` (archived 2026-12-22, PR #117, commit 0b31991) put
stage at 512 MB to compare it with 256 MB (issue #73). Its design.md D5 set the
decision rule before measuring: keep 512 only if the mean Init Duration falls by
200 ms or more and the added compute cost is under 1 USD a month. The first
condition failed: the mean Init Duration was 21.3 ms longer at 512 MB, not 200 ms
shorter. So stage returns to 256 MB, by this change. Prod stays at 256 MB. The
figures are in design.md D1 and, as aggregates, in ADR 0003.

## What Changes

- **The test goes back first.** `function-configuration-matches-the-inventory.tftest.hcl`
  gets its memory condition and `error_message` back exactly as at commit 3cc1869:
  256, and equal to the inventory, for both environments. It fails for stage only,
  because stage still sets 512. No RSpec example is added: the existing one already
  traces the scenario.
- **`stage.tfvars`.** `function_memory_size` is 256 again, the #73 comment above it
  is removed, and `function_memory_size (#73)` leaves the header. The header keeps
  `table_deletion_protection` as the one exception.
- **`main.tf` and `variables.tf`** are restored exactly as at commit 3cc1869, which
  removes the two header corrections and the description change of
  `function_memory_size` that `measure-memory-size` made.
- **ADR 0003.** The sentence "Follow-up (Phase 9): ..." in "Accepted finding:
  cold-start regression" is replaced by one that says 512 MB was measured against
  256 MB and that the fallback designs remain open. A new section "Measured: memory
  512 MB against 256 MB (#73)" before "## Consequences" records the rule, both sets
  of results, the verdict and one finding outside the rule. Aggregate figures only.
- **One modified requirement in `terraform-stack`.** "Every module input reproduces
  the live value" goes back to its text before `measure-memory-size`: memory 256 in
  the list of inputs, and deletion protection as the only exception. The scenario
  "Function configuration matches the inventory" says memory 256 again. The other
  four scenarios are copied unchanged.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `terraform-stack`: the requirement "Every module input reproduces the live value"
  loses its memory exception, and its scenario "Function configuration matches the
  inventory" names memory 256 for both environments.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected, and no file
  under `lib/` changes. `greeter-infra-modules` is not touched.
- Changed files: `infra/terraform/greeter-http/stage.tfvars`, `main.tf` and
  `variables.tf`, `infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`
  and `docs/adr/0003-telemetry-port-and-backends.md`.
- Not changed: `prod.tfvars`, `infra/terraform/inventory/`, `infra/terraform/shared/`,
  every workflow, `bin/`, `policy/`, `lib/`, `spec/`, `features/`, the lock file and
  every archived change.
- Expected effect in AWS: one in-place update of the stage Lambda function
  (`memory_size`, 512 to 256) and no prod change. The agent runs no command that
  reaches AWS.

## Non-goals

- No use of the finding outside the rule (the Billed Duration of a cold call fell by
  560.7 ms at 512 MB). The rule is not changed after the result. Using the finding
  needs a new change with its own rule, set before a new measurement.
- No change to `bin/tf-plan-check`. Release mode does not refuse a memory change
  (design.md D6), and this change leaves that as it is.
- No change to prod, to the inventory, to a workflow or to the HTTP or CLI contract.
- No new test example, and no committed load script.
