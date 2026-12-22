## Why

Stage and prod both run the greeter-http function at 256 MB. Lambda gives CPU in
proportion to memory, and the function's cold start is long: ADR 0003 records a
mean Init Duration of 1097.2 ms over 136 cold starts and lists "measure
`MemorySize` 512 against 256" as its follow-up (issue #73). Nobody has measured
it. This change puts stage at 512 MB so the two sizes can be compared on the same
release with the same load, and keeps prod at 256 MB. It is Wave 2 Card 8,
change 6.

Merging this change is the first real run of `.github/workflows/apply.yml`
(change `apply-on-merge`): the merge applies the stage change and then, after the
`prod` approval, an empty prod plan.

## What Changes

- **`stage.tfvars`.** `function_memory_size = 512`, with a short comment that
  names #73 and says the value differs from the inventory. `prod.tfvars` and every
  file in `infra/terraform/inventory` stay as they are: the inventory records what
  was adopted.
- **Comments that would become false.** The header of `stage.tfvars`, the header
  of `main.tf`, the header of `variables.tf` and the description of
  `function_memory_size` say that every value is the live value from the
  inventory. Each gets a short correction that names the exception.
- **One Terraform test.** `function-configuration-matches-the-inventory.tftest.hcl`
  asserts memory 512 when `var.environment` is `stage`, and 256, equal to the
  inventory, when it is `prod`. Every other assertion in the file is unchanged.
  The example in `spec/infra/terraform_tests_spec.rb` that traces this scenario
  already exists, so no example is added.
- **One modified requirement in `terraform-stack`.** "Every module input
  reproduces the live value" gains function memory as a second exception beside
  deletion protection. The scenario "Function configuration matches the
  inventory" says memory is 512 for stage and 256 for prod. The other four
  scenarios are copied unchanged.
- **The measurement and its decision rule** are recorded in `design.md`: the
  same release at both sizes, the same load, at least 50 cold starts at each
  size, figures from the Lambda REPORT lines. The rule is set before measuring:
  keep 512 in stage if the mean cold init falls by 200 ms or more and the added
  compute cost is under 1 USD a month, otherwise return stage to 256.
- **The rollout** is recorded in `design.md` too: the expected plan, what the
  merge starts, the rollback, and one hazard of release tags (design.md D6).

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `terraform-stack`: the requirement "Every module input reproduces the live
  value" allows function memory to differ from the inventory in stage (512, not
  256), and its scenario "Function configuration matches the inventory" names the
  two values.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected, and no file
  under `lib/` changes. `greeter-infra-modules` is not touched (the module
  `lambda-http-api` already takes `memory_size`).
- Changed files: `infra/terraform/greeter-http/stage.tfvars`, three comments in
  `main.tf` and `variables.tf` (and the header of `stage.tfvars`), and
  `infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`.
- Not changed: `prod.tfvars`, `infra/terraform/inventory/`, `infra/terraform/shared/`
  (the stage CD role already allows `lambda:UpdateFunctionConfiguration` on the
  stage function), every workflow, `bin/`, `policy/`, `lib/`, `spec/` and
  `features/`.
- Expected effect in AWS: one in-place update of the stage Lambda function
  (`memory_size`), and no prod change. The agent runs no command that reaches AWS;
  the user runs the measurement.

## Non-goals

- No change to prod. Prod changes only in a later pull request, after the decision
  rule in `design.md` D5 is applied. The result of the measurement goes into ADR
  0003 in that later change.
- No change to `bin/tf-plan-check`, `cd.yml`, `apply.yml` or the CD roles. The
  release-tag hazard in `design.md` D6 is handled by a rule, not by code.
- No committed load script. The load run is a one-off script under `tmp/`.
- No change to the HTTP or CLI contract, and no new memory input or variable.
