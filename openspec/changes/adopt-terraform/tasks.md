# Tasks

No task runs a command that reaches AWS. The agent may run only `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`,
tflint, checkov and conftest. Every new test carries `requirement:` and
`scenario:` tags (RSpec metadata) with the slugs of its OpenSpec requirement and
scenario, one test per scenario. Writing files under `spec/` and
`infra/terraform/greeter-http/tests/` needs the user to open the test guard
first.

## 1. Red tests

- [x] 1.1 Write `spec/infra/terraform_root_spec.rb` for these scenarios: "Modules are pinned to the v0.1.0 commit", "Terraform and provider versions are constrained", "The lock file covers both platforms", "Each environment has its own state key", "Locking uses the S3 lock file", "Import ids are not written in the configuration", "The root hashes the given package", "Every checkov skip has a reason", "Terraform tests use only the mock provider" and "Local Terraform files stay out of git" (S8). Verify that `bundle exec rspec spec/infra/terraform_root_spec.rb` fails with expectation failures because the files are missing.
- [x] 1.2 Write `spec/infra/terraform_imports_spec.rb` for "Import targets are exactly the module resources", "Every inventory resource has one import block with its live id" and "Unmanaged inventory entries are named". It reads `imports.tf`, both tfvars files and both inventories, with the 33 addresses and the unmanaged list of design.md D3 as fixed lists. Verify it fails with expectation failures.
- [x] 1.3 Write the six Terraform test files of design.md D4 in `infra/terraform/greeter-http/tests/`. Each has `mock_provider "aws"`, `mock_provider "archive"`, an `override_resource` per import target, `command = plan` runs and assertions against the inventory read with `jsondecode(file(...))`. Add the fixture `tests/fixtures/lambda-package.txt`. It must not be a `.zip`, because `.gitignore` ignores `*.zip` (S12).
- [x] 1.4 Write `spec/infra/terraform_tests_spec.rb`: one example per scenario in 1.3, tagged `terraform: true`, that runs `terraform init -backend=false` and then the file's `terraform test` for both tfvars files. In `spec/spec_helper.rb`, exclude `:terraform` unless `GREETER_TERRAFORM_TESTS=1`. Verify that `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` fails because the root does not exist, and that `bundle exec rspec spec/infra/terraform_tests_spec.rb` runs 0 examples.
- [x] 1.5 Write `spec/bin/tf_plan_check_spec.rb` with plan JSON fixtures in `spec/fixtures/tf_plan/` for the nine scenarios of "The plan gate allows only imports and two known updates", including "Gate output holds no attribute values" (S6) and "The planned package hash is printed" (S10). The S6 fixture holds distinctive `before` and `after` values that the example searches for in stdout and stderr. Verify it fails because `bin/tf-plan-check` is missing.
- [x] 1.6 Write `spec/bin/package_lambda_spec.rb` with a fake `gh` on `PATH` and fixture tarballs for "A verified release becomes the function zip", "The package hash is printed" (S10), "A checksum mismatch stops packaging", "A tarball without the built function stops packaging" and "A malformed tag is rejected". Verify it fails because the script is missing.
- [x] 1.7 Write `spec/bin/data_snapshot_spec.rb` (stubbed `Aws::DynamoDB::Client`, no network) for "The item count covers every page" and "Only real counter items are sampled". Write `spec/bin/data_compare_spec.rb` for "Unchanged data passes", "A dropped item count fails" and "A changed or missing guest count fails". Verify both fail because the scripts are missing.
- [x] 1.8 Write `spec/bin/availability_watch_spec.rb` with an injected clock, sleeper and HTTP client for the seven scenarios of "An availability watch records the service during cutover", including "A hostile version header is not written raw" (S7) with a value that holds an ANSI escape, a newline and 40 characters. Verify it fails because the script is missing.
- [x] 1.9 Write `spec/bin/tf_check_spec.rb` with fake `terraform`, `tflint` and `checkov` on `PATH` that log their arguments, for "The checks run in order and stop at the first failure" and "All checks pass". Verify it fails because the script is missing.
- [x] 1.10 Write `spec/workflows/terraform_job_spec.rb` for "The CI job has no AWS access" and "Tool versions are pinned" (S11). The second also reads `infra/terraform/greeter-http/.tflint.hcl`. Verify it fails because the job is missing.
- [x] 1.11 Write `spec/docs/adopt_terraform_docs_spec.rb` for "The ADR records the decision", "Every runbook step has a check and a recovery", "The runbook checks the state bucket before first use" (S9) and "Cutover files stay out of git and are removed" (S8). Verify it fails because the documents are missing.
- [x] 1.12 Run `bundle exec rubocop spec/` and verify no offenses. Run `bundle exec rspec` and verify that the only failures are in the files from this group, all expectation failures or missing-file errors, never syntax errors.

## 2. Terraform root

- [ ] 2.1 Write `versions.tf`, `providers.tf`, `main.tf`, `variables.tf` and `outputs.tf` in `infra/terraform/greeter-http/` as design.md D1 and D2 describe. Read the module interfaces with `git -C ../greeter-infra-modules show v0.1.0:modules/<name>/variables.tf`. Verify the version, module-source and package examples of `spec/infra/terraform_root_spec.rb` pass.
- [ ] 2.2 Write `imports.tf` with the 33 import blocks of design.md D3, every id built from root variables. Verify "Import targets are exactly the module resources" and "Import ids are not written in the configuration" pass.
- [ ] 2.3 Write `.tflint.hcl` with the aws ruleset pinned to an exact `version` (S11; greeter-infra-modules uses `0.50.0`), then run `terraform init -backend=false` and `terraform validate` in the root. Verify both succeed.
- [ ] 2.4 Lock the providers for darwin_arm64 and linux_amd64. The user runs `terraform providers lock -platform=darwin_arm64 -platform=linux_amd64` in the root, because the command is not on the agent's allowed list. Verify "The lock file covers both platforms" passes.
- [ ] 2.5 Add `.terraform/`, `*.tfstate`, `*.tfstate.*`, `*.tfplan` and `crash.log` to `.gitignore` (S8), without ignoring `.terraform.lock.hcl` or `infra/terraform/greeter-http/tests/fixtures/`. Verify "Local Terraform files stay out of git" passes and `git status --short` lists no file under `.terraform/`.

## 3. Environment values

- [ ] 3.1 Write `stage.tfvars` and `prod.tfvars` from the inventory files only, every value traceable to the source column of design.md D2 and D3, with `alarm_email = ""`. If the inventory lacks a value, stop and report it. Verify that `spec/infra/terraform_imports_spec.rb` passes.
- [ ] 3.2 Write `backend/stage.hcl` and `backend/prod.hcl`. Verify the two state examples of `spec/infra/terraform_root_spec.rb` pass.
- [ ] 3.3 Run `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` and verify all six examples pass for both environments.

## 4. Cutover scripts

- [ ] 4.1 Write `bin/tf-plan-check` as design.md D6 describes. It never prints a value from `before`, `after` or their `_sensitive` maps (S6). It replaces non-printable characters in addresses with `?` (S7). It prints the planned Lambda `source_code_hash` (S10). Verify `spec/bin/tf_plan_check_spec.rb` passes.
- [ ] 4.2 Write `bin/package-lambda` as design.md D7 describes, printing the zip's base64 SHA-256 after writing it (S10). Verify `spec/bin/package_lambda_spec.rb` passes.
- [ ] 4.3 Write `bin/data-snapshot` and `bin/data-compare` as design.md D8 describes. Verify both spec files pass.
- [ ] 4.4 Write `bin/availability-watch` as design.md D9 describes. It writes a version only when it matches `\A\d+\.\d+\.\d+\z` and has at most 32 characters, and otherwise records `invalid` and counts the probe as failed (S7). Verify `spec/bin/availability_watch_spec.rb` passes.
- [ ] 4.5 Write `bin/tf-check` as design.md D10 describes. Verify `spec/bin/tf_check_spec.rb` passes, then run `bin/tf-check` and verify it exits 0.

## 5. CI job

- [ ] 5.1 Add the "Terraform" job to `.github/workflows/ci.yml` as design.md D10 describes. Resolve each action's commit SHA for its release tag from GitHub, and add the tag as a comment. Install Terraform at an exact `1.17.<patch>` version, tflint at an exact version and checkov at an exact version (S11). Verify `spec/workflows/terraform_job_spec.rb` and the existing workflow specs pass.
- [ ] 5.2 Publish the Terraform trace. In `.github/workflows/ci.yml`, the "Terraform" job uploads `tmp/repo-trace-terraform.json` as an artifact. The Functional job, which merges the RSpec, Cucumber and pact traces, downloads that artifact and passes it to `bin/merge-repo-trace` with the other traces. Verify that the existing workflow specs pass and that the trace check reports every scenario of this change as covered (`bundle exec rspec spec/trace_check_spec.rb`).

## 6. Docs

- [ ] 6.1 Write `docs/adr/0004-terraform-replaces-sam.md`: the decision, the state bucket `greeterhq-tfstate-757721680185-eu-west-2` created with the AWS CLI, import instead of recreation, and the two allowed updates. Verify the ADR example passes.
- [ ] 6.2 Write `docs/runbooks/adopt-terraform.md` from design.md Migration Plan: stage before prod, each step with a "Check" line and an "If it fails" line, including the `data-compare` cases in design.md Risks. Add a state-bucket check before the first `terraform init` (versioning, public access block, default encryption, TLS-only policy; S9). Start with step 0: a rehearsal plan per environment while both stacks still exist, gated by `bin/tf-plan-check`, never applied, and its plan files deleted afterwards. Run every command from the repo root, with Terraform as `terraform -chdir=infra/terraform/greeter-http`. Write every file under the repo's `tmp/` and pass it as an absolute `$PWD` path: `tmp/lambda-<tag>.zip`, `tmp/<env>.tfplan`, `tmp/plan-<env>.json`, `tmp/<env>-before.json`, `tmp/<env>-after.json` and `tmp/<env>-watch.txt`. Never write a plan file in `infra/terraform/greeter-http`. End each environment by deleting its plan files (S8). Name the prod availability watch as the one exception to the rule that tooling never targets prod (S1). Compare the hash printed by `bin/package-lambda` with the one printed by `bin/tf-plan-check`, and check the zip again right before apply (S10). Verify the runbook example passes.

## 7. Verify and docs

- [ ] 7.1 Run `bin/tf-check` without AWS credentials and verify it exits 0.
- [ ] 7.2 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify 0 failures.
- [ ] 7.3 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [ ] 7.4 Run `bundle exec rubocop` and verify no offenses.
- [ ] 7.5 Run `sam validate --lint -t infra/template.yaml` with SAM telemetry off and no AWS credentials, and verify the template is still valid and unchanged (`git diff main -- infra/template.yaml` is empty).
- [ ] 7.6 Run `openspec validate adopt-terraform --strict` and verify it passes.
