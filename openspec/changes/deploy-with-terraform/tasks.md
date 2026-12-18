# Tasks

No task runs a command that reaches AWS. The agent may run only `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`,
tflint, checkov and conftest. Every new test carries `requirement:` and
`scenario:` RSpec metadata together, with the slugs of its OpenSpec requirement
and scenario, one test per scenario. Writing files under `spec/` and
`infra/terraform/greeter-http/tests/` needs the user to open the test guard
first. The user's AWS and GitHub steps are in `docs/runbooks/adopt-terraform.md`
("Deploy and roll back with Terraform"), not here.

## 1. Red tests

- [x] 1.1 Write `spec/bin/tf_plan_check_release_spec.rb` with the fixture `spec/fixtures/tf_plan/release-code-update.json` (one update of `module.api.aws_lambda_function.this`: `source_code_hash` and `filename`), one example per scenario of "Release mode of the plan gate allows only release-safe changes" except the CD summary scenario. Each failure case changes a copy of the fixture: a delete, a replace, an import, the function's `role`, the table's `deletion_protection_enabled` from `true` to `false`, its `billing_mode`, and "A change the CD role can't apply fails" (an alarm `threshold` update and an `aws_sns_topic_subscription` create, both named on stderr with the hint `apply from main first (runbook)`). Include the marker-value case. Verify it fails because `--release` is unknown (exit 2 with the usage line).
- [x] 1.2 Write `spec/workflows/cd_terraform_deploy_spec.rb`, parsing `.github/workflows/cd.yml`, for these scenarios:
  - "A deploy job applies the plan it gated", "No CD job calls SAM or CloudFormation", "Each job that assumes a CD role declares its environment" and "Release values reach the shell only through env";
  - all three of "The smoke checks, k6 and ZAP use the Terraform API endpoint";
  - "CD writes the gate's output to the job summary before applying".

  Verify each fails with an expectation failure against today's `cd.yml`.
- [x] 1.3 Update `spec/workflows/cd_workflow_spec.rb` (restore after a gate failure and after an SLO load test failure, corrupt artifact), `spec/workflows/cd_zap_spec.rb` (restore after a ZAP failure), `spec/workflows/cd_k6_spec.rb` ("deploy-dev exposes the API URL") and `spec/workflows/pact_cd_spec.rb` ("Prod smoke fails", which also checks that no `deploy-prod` step calls `infra/rollback.sh`) for the MODIFIED scenarios: `bin/package-lambda` for the good tag, the root at the failed commit, `release_tag` and `root_ref`, the release-mode gate and the apply in place of `sam deploy`, and `terraform output -raw api_endpoint` in place of `ApiBaseUrl`. Verify the changed examples fail with expectation failures.
- [x] 1.4 Write `spec/workflows/ci_release_zip_spec.rb` for the six scenarios of "The release job builds the Lambda zip without SAM" (including the zip layout check, `gh release create` with `--verify-tag`, and the dispatch after the publish), and update `spec/workflows/ci_workflow_spec.rb` for the MODIFIED api-description scenarios:
  - "The Lambda bundle stays free of the test gem" (the check runs on the staging directory, after the bundle install and before the zip);
  - "The tarball includes openapi.yaml";
  - "The release uploads openapi.yaml with its checksum".

  Remove the examples that require `sam build` and the removal of the CI bundle before it. Verify the new and changed examples fail with expectation failures.
- [x] 1.5 Update `spec/bin/package_lambda_spec.rb` for the MODIFIED requirement:
  - the stub `gh` also answers `release view --json assets` from its asset directory;
  - the existing tarball examples stay and now use a release with only a tarball;
  - new examples for "A zip release is used unchanged", a zip checksum mismatch (in "A checksum mismatch stops packaging") and "A release with neither form stops packaging".

  Verify the new examples fail with expectation failures.
- [x] 1.6 Terraform tests in `infra/terraform/greeter-http/tests/`:
  - add `release_tag = "v0.5.33"` and a 40-character `root_ref` to the `variables` block of the six existing files;
  - write `the-root-records-the-release-it-applied.tftest.hcl`: the outputs equal the variables, and `expect_failures` runs for a bad `release_tag` and a bad `root_ref`.

  Add one example tracing the new file to `spec/infra/terraform_tests_spec.rb`. Verify `terraform fmt -check` passes on the files, and that `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` fails only on the new file, with "Reference to undeclared output value", until task 2.1. The six existing files pass with the new variables, because Terraform ignores undeclared variables in a test file's `variables` block.
- [x] 1.7 Write `spec/docs/deploy_with_terraform_docs_spec.rb`:
  - "The runbook gives the order to turn CD on";
  - an untagged example that "Adopt the shared roles" step 1 expects only `{"name":"main","type":"branch"}`.

  Verify each fails with an expectation failure.
- [x] 1.8 Add untagged security examples (design.md S1, S3, S4, S5) to `spec/workflows/cd_terraform_deploy_spec.rb` and `spec/docs/deploy_with_terraform_docs_spec.rb`. These are security checks, not OpenSpec scenarios, so they carry no `requirement:` tag.
  - S1: `resolve` calls `gh api` on `compare/main...` for the resolved commit, accepts only `identical` or `behind`, and fails with a fixed message before writing its outputs.
  - S3: the release-mode gate step writes a fenced code block around the gate's output in `$GITHUB_STEP_SUMMARY`.
  - S4: each smoke step reads `api.ApiId` from `infra/terraform/inventory/greeter-http-<env>.json` in the main checkout and fails unless the URL is exactly `https://<api id>.execute-api.eu-west-2.amazonaws.com`, before writing `api_url` or `GREETER_BASE_URL`. A fixture copy of the job with the other environment's id must fail the check.
  - S5: the runbook has a release-immutability step before the step that enables CD, and says that the tag of an immutable release cannot be reused, so a bad release is fixed forward with a new patch tag.

  Verify each fails with an expectation failure.
- [x] 1.9 Run `bundle exec rubocop spec/` and verify no offenses. Run `bundle exec rspec` and verify that the only failures are in this group's files, every one an expectation failure.

## 2. The root

- [x] 2.1 Add `release_tag` and `root_ref` to `infra/terraform/greeter-http/variables.tf`, with no default and the validations of design.md D2, and outputs of the same name to `outputs.tf`. Verify `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb` passes and `bin/tf-check` exits 0.

## 3. Release mode of the plan gate

- [x] 3.1 Add `--release` to `bin/tf-plan-check` as design.md D4 describes, as a third module, leaving the adoption and shared modes unchanged, and update its header comment. Verify `spec/bin/tf_plan_check_release_spec.rb`, `spec/bin/tf_plan_check_spec.rb` and `spec/bin/tf_plan_check_shared_spec.rb` pass, and `bundle exec rubocop bin/tf-plan-check` reports no offense.

## 4. Package either release form

- [x] 4.1 Change `bin/package-lambda` as design.md D6 describes, and update its header comment. Verify `spec/bin/package_lambda_spec.rb` passes and `bundle exec rubocop bin/package-lambda` reports no offense.

## 5. The release job

- [x] 5.1 Rewrite the build, check, package and release steps of the `release` job in `.github/workflows/ci.yml` as design.md D7, D8 and D11 describe: keep the staging directory's `.bundle/config`, check the unzipped layout before upload, and publish with `gh release create "$TAG" --verify-tag` and the four files in place of `softprops/action-gh-release`, with the dispatch still last. Update the job's header comment and the release notes. Verify `spec/workflows/ci_release_zip_spec.rb`, `spec/workflows/ci_workflow_spec.rb`, `spec/workflows/security_ci_spec.rb` and `bin/check-action-pins .github/workflows/ci.yml` pass.

## 6. CD

- [x] 6.1 Rewrite `deploy-stage`, `restore-stage` and `deploy-prod` in `.github/workflows/cd.yml` as design.md D1, D3 and D5 describe, with `hashicorp/setup-terraform` pinned to the SHA ci.yml uses. Remove `aws-actions/setup-sam`, the "Debug OIDC claims" step, the `infra/rollback.sh` steps and every `STAGE_STACK_NAME` and `PROD_STACK_NAME` reference. Verify `spec/workflows/cd_terraform_deploy_spec.rb`, `cd_workflow_spec.rb`, `cd_k6_spec.rb`, `cd_zap_spec.rb` and `pact_cd_spec.rb` pass.
- [x] 6.2 Update the header comment of `cd.yml`: the flow, `AWS_DEPLOY_ROLE_ARN` as an environment variable on `stage` and `prod` (design.md D10), no stack-name variables, the API URL from the Terraform output, and why CD needs only the `main` branch policy. Verify `bin/check-action-pins .github/workflows/cd.yml` and `spec/workflows/security_ci_spec.rb` pass.
- [x] 6.3 In the `resolve` job, after the commit is resolved and before the outputs are written, refuse a commit that is not on main (design.md S1): `gh api "repos/${REPO}/compare/main...${sha}" --jq .status` must be `identical` or `behind`, and anything else fails with a fixed message that holds no dispatched value. Verify the S1 example of task 1.8 and the existing `resolve` examples of `spec/workflows/cd_workflow_spec.rb` pass.
- [x] 6.4 In `deploy-stage`, `restore-stage` and `deploy-prod`, write the gate's output to `$GITHUB_STEP_SUMMARY` inside a fenced code block (S3), and fail the smoke step unless the URL is exactly `https://<api id>.execute-api.eu-west-2.amazonaws.com` with the API id read from `infra/terraform/inventory/greeter-http-<env>.json` in the main checkout (S4: stage `lt3r6l2x4k`, prod `dhsuw1brrc`), before it is used or written as an output. Verify the S3 and S4 examples of task 1.8 and `spec/workflows/cd_terraform_deploy_spec.rb` pass.

## 7. Docs

- [x] 7.1 Add "Deploy and roll back with Terraform" to `docs/runbooks/adopt-terraform.md`, after "Adopt the shared roles", with the user's steps in the order of design.md Migration Plan. Use `TF` and `TFS` as in the rest of the runbook, and give the exact commands:
  - `gh variable set AWS_DEPLOY_ROLE_ARN --env stage --repo greeterhq/greeter-http --body "$(TFS output -raw cd_stage_role_arn)"`, and the same for prod with `cd_prod_role_arn`;
  - `gh variable delete AWS_DEPLOY_ROLE_ARN --repo greeterhq/greeter-http`;
  - `gh workflow enable cd.yml`;
  - the release.

  Add a roll-back subsection for prod using the last good tag. Add a note that a release needing a change other than the function's (an alarm, SNS, logs, the API, the canary, KMS or IAM) fails release mode, so the user first plans that change from main, gates it (adoption mode where it applies, otherwise by eye), and applies it, and only then tags the release (design.md D4). Give each numbered step a "Check" line and an "If it fails" line, and keep every file under `tmp/`. Verify `spec/docs/deploy_with_terraform_docs_spec.rb` and `spec/docs/adopt_terraform_docs_spec.rb` pass.
- [x] 7.2 Correct "Adopt the shared roles" step 1 to expect the `main` branch policy only, with the reason from design.md Context. Verify the untagged example of 7.1's spec passes.
- [x] 7.3 Update "Rollback" in `docs/observability.md` and the "Deploying" and "Cutting a release" sections of `README.md` for the zip, Terraform CD and the runbook, and remove the `sam deploy` of a release tarball from them. Verify `git grep -n -e 'tar.gz' -e 'sam deploy' -- docs/observability.md` finds nothing.
- [x] 7.4 Add to "Deploy and roll back with Terraform", before the step that enables CD, a step that turns on release immutability for `greeterhq/greeter-http` in the repository settings (design.md S5). Give it a "Check" line (the setting shows as on) and an "If it fails" line (do not enable CD). Add the note that the tag of an immutable release cannot be reused, so a bad release is fixed forward with a new patch tag. Verify the S5 example of task 1.8 and `spec/docs/deploy_with_terraform_docs_spec.rb` pass.

## 8. Verify and docs

- [x] 8.1 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify 0 failures.
- [x] 8.2 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [x] 8.3 Run `bundle exec rubocop` and `bin/tf-check` without AWS credentials, and verify no offenses and exit 0.
- [x] 8.4 Run `bin/check-action-pins` on every file in `.github/workflows/` and verify no problem.
- [x] 8.5 Run `git diff --exit-code main -- infra/template.yaml` and verify it exits 0: the template is unchanged against `main`. It stays until change 3.
- [x] 8.6 Run `openspec validate deploy-with-terraform --strict` and `openspec validate --all --strict`, and verify both pass.
