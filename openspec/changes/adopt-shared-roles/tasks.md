# Tasks

No task runs a command that reaches AWS. The agent may run only `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`,
tflint, checkov and conftest. Every new test carries `requirement:` and
`scenario:` RSpec metadata together, with the slugs of its OpenSpec requirement
and scenario, one test per scenario. Writing files under `spec/`,
`infra/terraform/greeter-http/tests/` and `infra/terraform/shared/tests/` needs
the user to open the test guard first. The user runs the shared root's plan
and apply, as `docs/runbooks/adopt-terraform.md` describes; no task here does.

## 1. Red tests

- [x] 1.1 Write `spec/infra/terraform_shared_root_spec.rb` for "All three roles use the pinned module", "The shared state has its own key" and "Four import blocks hold the live ids" (design.md D1, D3; ids resolved from `shared.tfvars` against `infra/terraform/inventory/shared.json`; `cd_stage_role` has no import block). Verify it fails with expectation failures because the root is missing.
- [x] 1.2 Write the Terraform tests of design.md D6 in `infra/terraform/shared/tests/`, with fixture policies in `tests/fixtures/`:
  Requirement slugs: the role-settings file traces `the-shared-root-adopts-the-github-oidc-roles-by-import`; the four T4 and T5 files trace `each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more`.
  - `role-settings-and-trust-match-the-decided-roles`: the prod role's live settings, including its live description unchanged, with subjects exactly `[<prefix>:environment:prod]`; the stage role `greeter-http-cd-stage`, description `OIDC deploy role for greeterhq/greeter-http CD (stage)`, path `/`, 3600 seconds, policy `greeter-http-cd-stage`, subjects exactly `[<prefix>:environment:stage]`; the SLO role unchanged.
  - `resource-star-is-limited-to-unscopable-actions-t4`: plans with both real CD policy files.
  - `a-scopable-action-on-resource-star-fails-the-plan-t4`: a fixture with `lambda:UpdateFunctionCode` on `*`.
  - `passrole-is-limited-to-its-own-function-role-t5`: plans with both real CD policy files.
  - `a-broad-or-unconditioned-passrole-fails-the-plan-t5`: one run each for `role/greeter-http-*`, the other environment's function role, a canary role, and the own function role without `iam:PassedToService`, for both the prod and the stage policy variable.

  Each has `mock_provider "aws"`, an `override_resource` per import target and `command = plan` runs, and the fail cases use `expect_failures` on `var.cd_prod_policy_file` or `var.cd_stage_policy_file`. Verify `terraform fmt -check` passes on them.
- [x] 1.3 Write `spec/infra/terraform_shared_tests_spec.rb`: one example per file in 1.2, tagged `terraform: true`, running `terraform init -backend=false -lockfile=readonly` and `terraform test -var-file=shared.tfvars -filter=tests/<file>`. Verify `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_shared_tests_spec.rb` fails because the root is missing.
- [x] 1.4 Write `spec/bin/tf_plan_check_shared_spec.rb` with the fixture `spec/fixtures/tf_plan/shared-adoption.json` (the four imports, the stage role and its policy created, the prod role's `assume_role_policy` and its policy's `policy` updated) for "The adoption plan passes the shared gate", expecting `plan-check: import 4, add 2, change 2, destroy 0`, and "Any other change fails the shared gate". The second example covers an SLO role change, an SLO policy change, a prod role description change, a create other than the stage role and its policy, a delete, a replacement and a missing import. Verify it fails because `--shared` is unknown.
- [x] 1.5 Write `spec/infra/cd_deploy_policy_spec.rb`, with the requirement slug `each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more`, for "Every root resource can be read", "Lambda updates are limited to its own function", "State access is limited to the service state" and "No delete, create or wildcard action is allowed", reading `policies/cd-deploy-prod.json` with `greeter-http-prod.json` and `policies/cd-deploy-stage.json` with `greeter-http-stage.json`. Each policy must name no ARN of the other environment, and no state key but its own `greeter-http/<env>.tfstate` and `.tflock`. The Lambda example also checks that `kms:CreateGrant` has the condition `Bool` `kms:GrantIsForAWSResource` `true` (design.md S8). Verify it fails because the policy files are missing.
- [x] 1.6 Update `spec/infra/slo_iam_spec.rb` and `spec/support/slo_iam_check.rb` for the slo-iam-policies delta:
  - the new requirement "Each CD role can only read its own environment's SLO resources" (slug `each-cd-role-can-only-read-its-own-environment-s-slo-resources`), checking both CD policy files, each with only its environment's 9 alarm ARNs and 1 dashboard ARN;
  - the modified report-role and extra-grant requirements, reading `policies/slo-report.json` and the `slo_report_subjects` in `shared.tfvars`.

  Remove `spec/fixtures/slo/cd-deploy-policy-others.json`. Verify the examples fail with expectation failures.
- [x] 1.7 Remove `spec/infra/cd_trust_policy_spec.rb` and `spec/infra/cd_deploy_policy_names_spec.rb`, for the reasons in design.md D6. Verify `bundle exec rspec spec/infra` no longer loads them.
- [x] 1.8 Update `spec/bin/tf_check_spec.rb`, `spec/infra/terraform_root_spec.rb` and `spec/workflows/terraform_job_spec.rb` for the modified "Local Terraform checks run without AWS" scenarios, so they cover both roots (order and stop, all pass, checkov skips, mock provider, git-ignore, tool pins). Verify the changed examples fail with expectation failures.
- [x] 1.9 Add to `spec/infra/terraform_shared_root_spec.rb` one example for "The function role variables match the inventories" (requirement slug `each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more`, scenario slug `the-function-role-variables-match-the-inventories`): `cd_prod_function_role_arn` and `cd_stage_function_role_arn` in `shared.tfvars` equal the function role ARNs in `infra/terraform/inventory/greeter-http-prod.json` and `greeter-http-stage.json`. Verify it fails with an expectation failure because `shared.tfvars` is missing.
- [x] 1.10 Add to `spec/infra/terraform_shared_root_spec.rb` one example, tagged `the-shared-root-adopts-the-github-oidc-roles-by-import` and `all-three-roles-use-the-pinned-module`, that `infra/terraform/shared/.terraform.lock.hcl` exists and locks only `hashicorp/aws`, at a version `>= 6.0, < 7.0` with at least two `h1:` hashes. Verify it fails because the lock file is missing.
- [x] 1.11 For the live-docs-traceability delta, add the fixture tree `spec/fixtures/trace_check/removed/` and the examples for "A requirement removed by an active change needs no tagged test" to `spec/trace_check_spec.rb`. Verify they fail with expectation failures. The trace logic is `RepoTrace::Check` in `spec/support/repo_trace/check.rb`, under `spec/`, so change it in this group: a requirement that an active change (not under `changes/archive/`) lists under REMOVED Requirements needs no tagged test, while tags on it still match. Verify the examples pass and the repository-wide trace example no longer reports `the-cd-role-has-exactly-the-cloudwatch-permissions-the-slo-resources-need`.
- [x] 1.12 Run `bundle exec rubocop spec/` and verify no offenses. Run `bundle exec rspec` and verify that the only failures are in this group's files, every one an expectation failure.

## 2. Shared root

- [x] 2.1 Write `versions.tf`, `providers.tf`, `variables.tf`, `main.tf`, `imports.tf`, `outputs.tf` and `.tflint.hcl` in `infra/terraform/shared/` as design.md D1 to D4 describe, and `backend/shared.hcl`.
  - `main.tf` has the modules `cd_prod_role`, `cd_stage_role` and `slo_report_role`; `outputs.tf` has `cd_prod_role_arn`, `cd_stage_role_arn` and `slo_report_role_arn`.
  - `variables.tf` carries the D4 validations on `cd_prod_policy_file` and `cd_stage_policy_file`, T5 comparing with `cd_prod_function_role_arn` and `cd_stage_function_role_arn`, plus a validation that every policy-file path starts with `policies/` or `tests/fixtures/` and contains no `..` (design.md S9).
  - Verify 1.1's module and backend examples pass, and `terraform -chdir=infra/terraform/shared init -backend=false` and `validate` succeed.
  - Verify that `terraform -chdir=infra/terraform/shared test -var-file=shared.tfvars -var cd_prod_policy_file=../README.md` fails on the path validation.
- [x] 2.2 Lock the providers for darwin_arm64 and linux_amd64. The user runs `terraform -chdir=infra/terraform/shared providers lock -platform=darwin_arm64 -platform=linux_amd64`, because the command is not on the agent's allowed list. Verify the lock example of `spec/infra/terraform_root_spec.rb` still passes and the lock example of task 1.10 passes.

## 3. Policies and values

- [x] 3.1 Move `infra/slo-report-policy.json` to `infra/terraform/shared/policies/slo-report.json`, unchanged, and remove `infra/cd-deploy-policy.json`. Write `policies/cd-deploy-prod.json` and `policies/cd-deploy-stage.json` as the Terraform deploy policies of design.md D4, each with only its own environment's ARNs from `infra/terraform/inventory/greeter-http-<env>.json`, `iam:PassRole` only on its own function role (S7), its own state key and lock only, and `kms:CreateGrant` in its own statement `KmsGrantForLambda`, with `Bool` `kms:GrantIsForAWSResource` `true` (S8; design.md D4). If an ARN is missing from the inventory, stop and report it. Verify 1.5, 1.6 and the T4 and T5 tests pass.
- [x] 3.2 Write `infra/terraform/shared/shared.tfvars`: the prod CD role and the SLO role from `infra/terraform/inventory/shared.json` only, the prod role's subjects exactly `[<prefix>:environment:prod]`, the stage role values of design.md D2, and each environment's function role ARN from its service inventory. No email, secret or token. Verify 1.1's import example and the role-settings test pass.
- [x] 3.3 Remove `trust.json` and `infra/slo-report-trust-policy.json`. Move `infra/cd-deploy-policy.md` and `infra/slo-report-role.md` into `infra/terraform/shared/policies/README.md`, rewritten for D4. Update the references in `.github/workflows/slo-report.yml` comments and `docs/observability.md`. Verify `git grep -n -e trust.json -e slo-report-trust-policy -e infra/cd-deploy-policy` finds nothing outside `openspec/`.
- [x] 3.4 Run `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_shared_tests_spec.rb` and verify all examples pass.

## 4. Scripts and CI

- [x] 4.1 Add the `--shared` mode to `bin/tf-plan-check` as design.md D5 describes, leaving the adoption mode unchanged. Verify `spec/bin/tf_plan_check_shared_spec.rb` and `spec/bin/tf_plan_check_spec.rb` pass.
- [x] 4.2 Extend `bin/tf-check` to both roots as design.md D7 describes. Verify `spec/bin/tf_check_spec.rb` passes, then run `bin/tf-check` and verify it exits 0.
- [x] 4.3 In the "Terraform" CI job, install the tflint ruleset for `infra/terraform/shared` too, with the same token-scoped step. Verify `spec/workflows/terraform_job_spec.rb`, the other workflow specs and `bin/check-action-pins .github/workflows/ci.yml` pass.

## 5. Docs

- [x] 5.1 Add "Adopt the shared roles" to `docs/runbooks/adopt-terraform.md`, with the order the user runs (design.md D8):
  1. read both GitHub environments' deployment branch policies with `gh api repos/greeterhq/greeter-http/environments/<env>`, and stop unless only `main` and `v*` tags are allowed (S11);
  2. the rehearsal plan;
  3. `bin/tf-plan-check --shared`, expecting `import 4, add 2, change 2, destroy 0`;
  4. the review of the prod trust diff and both CD policies;
  5. the apply from main;
  6. in place of a CD-role plan, which cannot be run from a workstation (S10): `aws iam simulate-principal-policy --policy-source-arn <cd role arn>` for `greeter-http-cd-deploy` and for `greeter-http-cd-stage`, for every D4 action on its own resources, expecting `allowed`, and for a sample of delete actions, the other environment's ARNs and state, and `greeter-http/shared.tfstate`, expecting `implicitDeny`.

  Note that `greeter-http-cd-deploy` stops accepting stage tokens after the apply. Give each numbered step a "Check" line and an "If it fails" line, keep every file under `tmp/`, and end by removing the plan files. Verify `spec/docs/adopt_terraform_docs_spec.rb` passes.

## 6. Verify and docs

- [x] 6.1 Run `bin/tf-check` without AWS credentials and verify it exits 0.
- [x] 6.2 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify 0 failures.
- [x] 6.3 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [x] 6.4 Run `bundle exec rubocop` and verify no offenses.
- [x] 6.5 Run `sam validate --lint -t infra/template.yaml` with SAM telemetry off and no AWS credentials, and verify the template is still valid and unchanged against `main`. It stays until change 3.
- [x] 6.6 Run `openspec validate adopt-shared-roles --strict` and `openspec validate --all --strict`, and verify both pass.
