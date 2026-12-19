# Tasks

No task runs a command that reaches AWS. The agent may run only `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`,
tflint, checkov and `bin/tf-check`. Writing files under `spec/`,
`infra/terraform/shared/tests/` and `infra/terraform/greeter-http/tests/` needs
the user to open the test guard first.
Every new test carries `requirement:` and `scenario:` RSpec metadata with the
slugs of its OpenSpec requirement and scenario, one test per scenario. The
user's AWS and GitHub steps are in `docs/runbooks/adopt-terraform.md` ("Turn
on drift detection"), including turning deletion protection on (design.md D6).

## 1. Red tests

Files: `spec/support/drift_policy_check.rb`, `spec/infra/drift_policy_spec.rb`,
`spec/infra/terraform_shared_root_spec.rb`, `spec/bin/tf_plan_check_shared_spec.rb`,
`spec/fixtures/tf_plan/shared-drift-role.json`, `spec/workflows/drift_workflow_spec.rb`,
`spec/fixtures/drift/bin/{terraform,aws,bundle,gh,curl,wget,sam}`,
`spec/docs/detect_drift_docs_spec.rb`,
`infra/terraform/shared/tests/role-settings-and-trust-match-the-decided-roles.tftest.hcl`,
`infra/terraform/shared/tests/the-drift-policy-is-read-only.tftest.hcl`,
`infra/terraform/shared/tests/a-write-in-the-drift-policy-fails-the-plan.tftest.hcl`
and its fixtures `infra/terraform/shared/tests/fixtures/drift-{passrole,put-object,update-function-code}.json`,
and `infra/terraform/greeter-http/tests/logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl`.

- [ ] 1.1 Write `spec/support/drift_policy_check.rb` and `spec/infra/drift_policy_spec.rb` for the five policy scenarios of "The drift role can only read both environments' resources and service state" (every resource of both environments, the exact Sids of design.md D2 with `CloudWatchDescribeAlarms` equal to the CD policies' statement, state, no write), building the expected reads from `CdDeployPolicyCheck.resources` of both environments and `CdDeployPolicyCheck::READS`. Verify each fails with an expectation failure because `policies/drift.json` is missing.
- [ ] 1.2 Update `spec/infra/terraform_shared_root_spec.rb` for the MODIFIED scenarios: four module blocks with `drift_role`; `drift_role` has no import block; and the output `drift_role_arn`. Verify the changed examples fail with expectation failures.
- [ ] 1.3 Add to `spec/bin/tf_plan_check_shared_spec.rb`, with the fixture `spec/fixtures/tf_plan/shared-drift-role.json` (the two creates of `module.drift_role` and no-ops for the other eight resources), one example for "The drift role plan passes the shared gate" and cases in "Any other change fails the shared gate": an update alongside the creates, an import alongside the creates, a third create, and a delete. Verify the passing example fails with an expectation failure and the existing examples still pass.
- [ ] 1.4 Write `spec/workflows/drift_workflow_spec.rb` for the five scenarios of "A nightly workflow plans each environment with the drift role", the four of "Drift fails the job and is summarised without values" and the three of "Each table must have deletion protection on". Run the role-ARN check, output-check, plan and protection steps with `/bin/bash -e -o pipefail -c` under `unsetenv_others: true`, `PATH` set to `spec/fixtures/drift/bin` then `/usr/bin:/bin`, a temporary `HOME`, and only the step's env with `${{ }}` values replaced, failing if that env names an `AWS_*`, `GH_*`, `GITHUB_TOKEN` or proxy variable. The `#!/bin/sh` stubs log to `FAKE_TOOL_LOG`; `terraform` answers `output -raw` and `plan` from `FAKE_*` variables, writes the plan text to stdout and an `Error:` line with detail lines to stdout and stderr, and takes its exit code from `FAKE_PLAN_EXIT`, `aws` answers `dynamodb describe-table` from `FAKE_PROTECTION`, and `gh`, `curl`, `wget`, `sam` and `bundle` fail. Verify each fails with an expectation failure because `drift.yml` is missing.
- [ ] 1.5 Write `spec/docs/detect_drift_docs_spec.rb` for the two scenarios of "The runbook turns on drift detection". Verify each fails with an expectation failure.
- [ ] 1.6 Terraform tests in `infra/terraform/shared/tests/`: add the drift role's name, path, session, policy name and subject to `role-settings-and-trust-match-the-decided-roles.tftest.hcl`; write `the-drift-policy-is-read-only.tftest.hcl` (the plan with the real file succeeds, every action of `drift.json` is a read and no statement names a `.tflock` or `shared.tfstate`) and `a-write-in-the-drift-policy-fails-the-plan.tftest.hcl` (one run per fixture, each with `expect_failures = [var.drift_policy_file]`). Add the two new files to the trace in `spec/infra/terraform_shared_root_spec.rb` if that spec traces test files. Verify `terraform fmt -check` passes on them and `terraform test -var-file=shared.tfvars` in `infra/terraform/shared` fails on the new runs because `drift_policy_file` and `module.drift_role` do not exist.
- [ ] 1.7 In `infra/terraform/greeter-http/tests/logs-table-and-api-stage-settings-match-the-inventory.tftest.hcl`, change the deletion protection assertion for the MODIFIED terraform-stack scenario "Logs, table and API stage settings match the inventory": `var.table_deletion_protection == true`, with no comparison with the inventory's `DeletionProtectionEnabled` (design.md D6 and its inventory risk), and an error message that says why. Change no other assertion. Verify `terraform fmt -check` passes and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` fails only on that file, for both tfvars files, because they still set `false`.
- [ ] 1.8 Run `bundle exec rubocop spec/` and verify no offenses. Run `bundle exec rspec` and verify that the only failures are in this group's files, every one an expectation failure.

## 2. The shared root and the drift policy

- [ ] 2.1 Write `infra/terraform/shared/policies/drift.json` as design.md D2 describes, every ARN from `infra/terraform/inventory/greeter-http-<env>.json` and the CD policies. Verify `spec/infra/drift_policy_spec.rb` passes.
- [ ] 2.2 Add `module "drift_role"`, the variables `drift_role_name`, `drift_description`, `drift_policy_name`, `drift_subjects` and `drift_policy_file` with the validations of design.md D1, their values in `shared.tfvars`, and the output `drift_role_arn`. Update the header comments of `main.tf` and `imports.tf` (no import block for the drift role). Verify `spec/infra/terraform_shared_root_spec.rb` passes and `bin/tf-check` exits 0, so every shared Terraform test passes.
- [ ] 2.3 Add the drift role and `drift.json` to `infra/terraform/shared/policies/README.md`: the role table, a section with the Sid table of design.md D2, the trust and why it is shared with the SLO report role (design.md S1), and why there is no lock file and no `shared.tfstate`. Verify `git grep -n 'greeter-http-drift' -- infra/terraform/shared/policies/README.md` finds the role table row.
- [ ] 2.4 Set `table_deletion_protection = true` in `infra/terraform/greeter-http/stage.tfvars` and `prod.tfvars`, and update the description of `table_deletion_protection` in `infra/terraform/greeter-http/variables.tf` to say it is on, turned on once with `update-table` (design.md D6). Change nothing else in the service root. Verify `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` passes and `bin/tf-check` exits 0.

## 3. The workflow and the shared gate

- [ ] 3.1 Add the drift role shape to `TfPlanCheckShared` in `bin/tf-plan-check` as design.md D4 describes, and update its header comment and usage line. Verify `spec/bin/tf_plan_check_shared_spec.rb`, `spec/bin/tf_plan_check_spec.rb` and `spec/bin/tf_plan_check_release_spec.rb` pass and `bundle exec rubocop bin/tf-plan-check` reports no offense.
- [ ] 3.2 Write `.github/workflows/drift.yml` as design.md D3 describes, with a header comment (triggers, auth, the required variable `AWS_DRIFT_ROLE_ARN`, what fails the run, and where the full plan goes), every action pinned to the SHA the other workflows use. Verify `spec/workflows/drift_workflow_spec.rb` and `spec/workflows/security_ci_spec.rb` pass and `bin/check-action-pins .github/workflows/drift.yml` reports no problem.

## 4. Runbook

- [ ] 4.1 Add "Turn on drift detection" to `docs/runbooks/adopt-terraform.md`, after "Apply a change to the CD policies", with `TFS` as in the rest of the runbook, every file under `tmp/`, and the steps of design.md Migration Plan in this order:
  1. merge;
  2. plan the shared root from main to `$PWD/tmp/shared.tfplan`, write `$PWD/tmp/plan-shared.json`, and gate it with `bin/tf-plan-check --shared "$PWD/tmp/plan-shared.json"` (`import 0, add 2, change 0, destroy 0`);
  3. `TFS apply "$PWD/tmp/shared.tfplan"`, then remove the plan files;
  4. for each environment's table (from `infra/terraform/inventory/greeter-http-<env>.json`), `aws dynamodb update-table --table-name <table> --deletion-protection-enabled` with the user's admin profile, checked by `aws dynamodb describe-table --table-name <table> --query Table.DeletionProtectionEnabled --output text` printing `True`;
  5. cut release v0.5.34 (as "Deploy and roll back with Terraform" step 5), checked by the "Plan gate" summary of `deploy-stage` and `deploy-prod` showing `import 0, add 0, change 1, destroy 0` with only the Lambda listed;
  6. `gh variable set AWS_DRIFT_ROLE_ARN --repo greeterhq/greeter-http --body "$(TFS output -raw drift_role_arn)"`;
  7. `gh workflow run drift.yml --repo greeterhq/greeter-http --ref main`, checked by no drift and protection `True` in both environments.

  Give each step a "Check" line and an "If it fails" line. Verify `spec/docs/detect_drift_docs_spec.rb` and `spec/docs/adopt_terraform_docs_spec.rb` pass.
- [ ] 4.2 Add the subsection "When drift is reported": read the addresses and the `Plan:` line in the job summary; make the live value match the reviewed configuration on main through a release, changing the configuration on main first when the live value is the one to keep; never apply the service root locally (design.md D6). A failing deletion protection check is fixed with the same `aws dynamodb update-table --deletion-protection-enabled` command, then a manual `drift.yml` run; never by setting the value to `false`. After a "Roll back prod" (which keeps its local apply), the next drift run reports `module.api.aws_lambda_function.this` with only `filename` changed, the local zip path: say that this is expected and clears at the next CD deploy, and that any other changed attribute is real drift. Verify `spec/docs/detect_drift_docs_spec.rb` passes.

## 5. Verify and docs

- [ ] 5.1 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify 0 failures.
- [ ] 5.2 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [ ] 5.3 Run `bundle exec rubocop` and verify no offenses.
- [ ] 5.4 Run `bin/tf-check` without AWS credentials and verify exit 0, and that checkov on `infra/terraform/shared` reports no new finding.
- [ ] 5.5 Run `bin/check-action-pins` on every file in `.github/workflows/` and verify no problem.
- [ ] 5.6 Run `openspec validate detect-drift --strict` and `openspec validate --all --strict`, and verify both pass.
