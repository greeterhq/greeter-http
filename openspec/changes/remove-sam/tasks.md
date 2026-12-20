# Tasks

No task runs a command that reaches AWS, or `sam`, `gh`, or `terraform init`,
`plan`, `apply` or `import` against a backend; `bin/tf-check` uses
`init -backend=false`. Writing or deleting files under `spec/`, `features/` and
`infra/terraform/greeter-http/tests/` needs the user to open the test guard
first; groups 2 to 6 change none of them. Every tagged test carries
`requirement:` and `scenario:` RSpec metadata with the slugs of its OpenSpec
requirement and scenario, one test per scenario. The user's GitHub and release
steps are in `docs/runbooks/adopt-terraform.md` ("Remove SAM"), and the user
removes the stale `.talismanrc` entries in the implementation commit
(design.md D5).

## 1. Red tests

Files written: `spec/tooling/sam_tooling_mentions_spec.rb`,
`spec/perf/cloudwatch_init_duration_spec.rb`, `spec/docs/remove_sam_docs_spec.rb`,
`spec/fixtures/action_pins/major_tag_comment.yml`.
Files changed: `spec/bin/check_action_pins_spec.rb`,
`spec/workflows/security_ci_spec.rb`, `spec/bin/security_scan_spec.rb`,
`spec/infra/terraform_imports_spec.rb` (comment only).
Files deleted: `spec/infra/template_retention_spec.rb`,
`spec/fixtures/action_pins/major_only.yml` (reasons in 1.4 and 1.2).

- [x] 1.1 Write `spec/tooling/sam_tooling_mentions_spec.rb` as design.md D1 describes: the module `SamToolingMentions` with the pattern, the excluded paths and the allowlist (each with its reason), and four examples tagged `requirement: 'no-tracked-file-mentions-sam-tooling'` with the scenarios `a-mention-outside-the-excluded-paths-fails-and-is-named`, `matching-ignores-case`, `excluded-paths-are-not-scanned` and `the-repository-mentions-no-sam-tooling-outside-the-excluded-paths`. The first three build a temporary git repository (`git init`, write, `git add`, no commit). Security finding S2: the module lists files with `git ls-files -s -z` and skips tracked symlinks (mode `120000`); the "Excluded paths are not scanned" example adds a tracked symlink to a file outside the temporary repository whose line is `sam deploy`, and expects no problem. The fourth runs on this repository and fails with every `"<path>:<line>: <text>"` in its message. Verify the first three pass, and the fourth fails with an expectation failure that lists, among others, the `infra/template.yaml` mentions in `README.md` and `docs/observability.md`, and lines of `infra/template.yaml`, `infra/rollback.sh`, `bin/check-action-pins`, `bin/security-scan` and `perf/cloudwatch_init_duration.rb`.
- [x] 1.2 In `spec/bin/check_action_pins_spec.rb`: retag the three examples tagged `every-action-is-pinned-to-a-commit-sha` with `every-action-is-pinned-to-a-commit-sha-with-no-exceptions`; delete the example "accepts a major tag comment only for aws-actions/setup-sam" and its fixture `spec/fixtures/action_pins/major_only.yml` (they test the setup-sam exception of the REMOVED "Every action is pinned to a commit SHA"); and extend the SHA example with the new fixture `major_tag_comment.yml` (`actions/setup-go@<40 hex> # v5` and `actions/checkout@<40 hex> # v7.0.1`): only the `actions/setup-go` line is reported, with "SHA has no exact vX.Y.Z tag comment", and `bin/check-action-pins` does not contain `MAJOR_ONLY`. Verify the SHA example fails only on the `MAJOR_ONLY` expectation and the other two pass.
- [x] 1.3 In `spec/workflows/security_ci_spec.rb`, retag the examples for `workflows-in-this-repo-pin-every-action` and `lint-job-installs-and-runs-pinact` with `every-action-is-pinned-to-a-commit-sha-with-no-exceptions`, and extend the "audits the committed lockfile" example (scenario `security-test-job-audits-the-committed-lockfile-with-no-bypass`) with: the Security Test job's steps and `bin/security-scan` do not contain `cfn-lint`. In `spec/bin/security_scan_spec.rb`, make the `cfn-lint` stub log its call and expect, in both examples, that it was never called; reword the header comment to name the stubs `bundle` and `checkov` plus the logging `cfn-lint` stub. Security finding S1: add to `spec/workflows/security_ci_spec.rb` an untagged example "installs checkov at the version the Terraform job pins": the Security Test job's install step runs `pipx install checkov==<v>` and `pip install --user checkov==<v>`, where `<v>` is the version the Terraform job's "Install checkov" step pins (read from `ci.yml`, not written in the spec). Verify the three changed examples fail with expectation failures naming `cfn-lint`, the new example fails with an expectation failure because the install step has no version, and the retagged ones pass.
- [x] 1.4 Delete `spec/infra/template_retention_spec.rb`: it reads `infra/template.yaml` only for the REMOVED stack-retention "Every template resource is retained". Verify `git grep -ln "infra/template.yaml" -- spec features` lists only `spec/tooling/sam_tooling_mentions_spec.rb`.
- [x] 1.5 Write `spec/perf/cloudwatch_init_duration_spec.rb`, untagged (no OpenSpec scenario describes the script), as design.md D4 describes. It runs the script with stub `aws` and `terraform` (logging their arguments) first on `PATH`, `AWS_PROFILE` and `AWS_REGION` set, and no AWS credentials; the `aws` stub answers `logs filter-log-events` with two `Init Duration` lines and fails for anything else. Examples: with the argument `greeter-http-stage-GreeterFunction-abc` it reads `/aws/lambda/greeter-http-stage-GreeterFunction-abc`, never calls `terraform` or `aws cloudformation`, and prints `cold starts     : 2`; with no argument it calls `terraform -chdir=infra/terraform/greeter-http output -raw function_name` and uses its output; with no argument and a failing or empty `terraform`, or with the argument `bad;name`, it exits 2 with a usage line and calls no `aws`; the script's text matches neither `/cloudformation/i` nor `sam-app`. Verify each fails with an expectation failure, not a load error.
- [x] 1.6 Write `spec/docs/remove_sam_docs_spec.rb`, untagged. It checks that `docs/runbooks/adopt-terraform.md` has a `## Remove SAM` section whose numbered steps are, in order: the merge; `gh variable delete STAGE_STACK_NAME --repo greeterhq/greeter-http`; release `v0.5.35` with `import 0, add 0, change 1, destroy 0`; and the version check naming `lt3r6l2x4k`, `dhsuw1brrc`, `X-Greeter-Synthetic: true` and `x-greeter-version: 0.5.35`, each step with a `Check:` and an `If it fails:` line. It also checks that `README.md` and `docs/observability.md` contain no word `SAM` (`/\bSAM\b/`), that `README.md` documents `bundle exec rackup` and does not mention `env.json`, and that `docs/adr/0004-terraform-replaces-sam.md` has the status `Accepted`. Verify every example fails with an expectation failure except the ADR one, which passes (design.md D10).
- [x] 1.7 Reword the comment `# Metric alarm resource name => CloudFormation logical id.` in `spec/infra/terraform_imports_spec.rb` to name the logical id of the deleted template without the word CloudFormation, and change nothing else. Verify `bundle exec rspec spec/infra/terraform_imports_spec.rb` passes.
- [x] 1.8 Run `bundle exec rubocop spec/` and verify no offenses. Run `bundle exec rspec` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify that the only failures are the repository example of 1.1, the SHA example of 1.2, the three changed examples and the new checkov example of 1.3, the examples of 1.5 and the README, observability and runbook examples of 1.6, each an expectation failure. The trace-check example of `spec/trace_check_spec.rb` must pass.

## 2. Remove SAM files and tools

- [x] 2.1 Delete `infra/template.yaml`, `infra/rollback.sh` and `env.json.example`. Verify `ls infra` shows only `terraform`, and `bundle exec rspec spec/workflows/cd_terraform_deploy_spec.rb spec/workflows/pact_cd_spec.rb` passes.
- [x] 2.2 Remove cfn-lint as design.md D2 describes: in `bin/security-scan`, delete the cfn-lint section and the `TEMPLATE` variable and update the header list; in `.github/workflows/ci.yml`, change the step "Install IaC scanners (cfn-lint, checkov)" to "Install IaC scanner (checkov)" with `pipx install checkov==3.4.14 || pip install --user checkov==3.4.14`, the version the Terraform job pins (security finding S1), rename the scan step "Aggregate security scanners (bundle-audit + checkov)", and take cfn-lint out of the header's `security` lines and the security section comment. Verify `bundle exec rspec spec/workflows/security_ci_spec.rb spec/bin/security_scan_spec.rb` passes.
- [x] 2.3 Remove `MAJOR_ONLY`, `MAJOR_COMMENT`, their check in `problem_for` and the exception lines of the header comment from `bin/check-action-pins` (design.md D3). Verify `bundle exec rspec spec/bin/check_action_pins_spec.rb` passes and `bin/check-action-pins .github/workflows/*.yml` exits 0.

## 3. The perf script

- [x] 3.1 Change `perf/cloudwatch_init_duration.rb` as design.md D4 describes: the function name from the first argument, else from `terraform -chdir=infra/terraform/greeter-http output -raw function_name` (an argument array, its exit status checked), validated against `\A[A-Za-z0-9_-]{1,64}\z`, with a usage line and exit 2 before any `aws` call when there is none; no `STACK`, no `sam-app` and no `aws cloudformation` call; the header comment shows both usages and says the terraform fallback reads the state of the backend the root was initialised with. Keep the report lines. Verify `bundle exec rspec spec/perf/cloudwatch_init_duration_spec.rb spec/bin/cold_start_gate_spec.rb` passes and `bundle exec rubocop perf/cloudwatch_init_duration.rb` reports no offense.

## 4. Comments that name SAM tooling

Comment-only edits: no code, step, key or value changes. Each task verifies
that `git diff -U0 <file>` changes only comment lines.

- [x] 4.1 `.github/workflows/cd.yml` (lines 57 and 183: no stack-name variable, CD reads no stack; the CD role cannot deploy outside Terraform), `ci.yml` (line 24: the `release` job builds the Lambda zip) and `slo-report.yml` (line 18: `PROD_API_ID` keeps the role from looking the API up). Verify `bundle exec rspec spec/workflows` passes and `bin/check-action-pins .github/workflows/*.yml` exits 0.
- [x] 4.2 `.gitignore` as design.md D9 describes: delete `/.aws-sam/`, rename the section comment "Build artifacts", and reword the comments above `/env.json` and `/samconfig.toml` without naming SAM tooling, keeping both entries. Verify `git check-ignore env.json samconfig.toml tmp/x` prints all three, and `bundle exec rspec spec/infra/terraform_root_spec.rb` passes.
- [x] 4.3 `lib/greeter_http/app.rb` (two comments: DynamoDB Local and local runtimes, without `sam local`) and `lambda_function.rb` (the gems under `vendor/bundle` come from the release job's bundle install). Verify `bundle exec rspec spec/app_spec.rb spec/composition` passes and `bundle exec rubocop lib lambda_function.rb` reports no offense.
- [x] 4.4 `infra/terraform/shared/policies/README.md` line 162: the role cannot read stack resources, which is why the workflow takes the API id from `PROD_API_ID`, without the word CloudFormation. Verify `bin/tf-check` exits 0.

## 5. Docs

- [x] 5.1 Rewrite the SAM parts of `README.md` as design.md D10 describes: the Architecture line for `infra/template.yaml` becomes the Terraform roots; drop the SAM CLI from Requirements; replace "Building" with how the release job builds the zip (and `bin/package-lambda`); keep "Locally with Rack" as the local way, with DynamoDB Local through `GREETER_DYNAMODB_ENDPOINT`, and reword its note on what `rackup` does not cover (line 465) to point at the spec suite (`spec/adapters/lambda_handler_spec.rb` and the release zip checks) and a stage deploy instead of `sam local`; delete "Locally with the SAM CLI" and the `sam local invoke` of "Invoking the handler directly"; in "Deploying", "Tearing down", logs and "Configuration", point at CD, Terraform and the runbook; update the cold-start section to `bundle exec ruby perf/cloudwatch_init_duration.rb [FUNCTION_NAME]`; in "Dependency scanning and pinned actions", drop cfn-lint and the setup-sam exception; and reword the release notes so no word `SAM` is left. Verify the README examples of `spec/docs/remove_sam_docs_spec.rb` pass.
- [x] 5.2 In `docs/observability.md`, line 125: `Stack` is the stack name the root passes as `GREETER_STACK_NAME`; line 221: the Synthetics canary of the observability module. Verify the observability example of `spec/docs/remove_sam_docs_spec.rb` and `bundle exec rspec spec/docs` pass.
- [x] 5.3 Add `## Remove SAM` at the end of `docs/runbooks/adopt-terraform.md`, with the steps of design.md Migration Plan in this order, each with a `Check:` and an `If it fails:` line: 1. merge (Check: the CI run on the merge commit is green); 2. `gh variable delete STAGE_STACK_NAME --repo greeterhq/greeter-http` (Check: `gh variable list --repo greeterhq/greeter-http` no longer lists it, and still lists `PROD_STACK_NAME`, design.md D6); 3. release v0.5.35 as "Deploy and roll back with Terraform" step 5 (Check: the "Plan gate" summaries of `deploy-stage` and `deploy-prod` show `import 0, add 0, change 1, destroy 0` with only the Lambda); 4. one malformed request per API, which writes nothing: `curl -s -o /dev/null -D - -X POST -H 'Content-Type: application/json' -H 'X-Greeter-Synthetic: true' --data '{' https://<id>.execute-api.eu-west-2.amazonaws.com/greetings` for `lt3r6l2x4k` (stage) and `dhsuw1brrc` (prod) (Check: each prints `x-greeter-version: 0.5.35`). Verify `bundle exec rspec spec/docs` passes.
- [x] 5.4 ADR 0004 is already Accepted (design.md D10). Verify `grep -A2 '^## Status' docs/adr/0004-terraform-replaces-sam.md` shows `Accepted`, and change nothing.

## 6. Verify and docs

`sam validate` from the project's task rules is not run: the user does not
allow `sam`, and the template is deleted.

- [x] 6.1 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset and no AWS credentials, and verify 0 failures.
- [x] 6.2 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [x] 6.3 Run `bundle exec rubocop` and verify no offenses.
- [x] 6.4 Run `bin/tf-check` without AWS credentials and verify exit 0.
- [x] 6.5 Run `bin/check-action-pins .github/workflows/*.yml` and verify exit 0.
- [x] 6.6 Run `git grep -n -i -E 'sam deploy|sam build|sam local|aws-actions/setup-sam|cloudformation|describe-stacks|infra/template\.yaml' -- . ':(exclude)docs/adr/**' ':(exclude)openspec/**' ':(exclude)infra/terraform/inventory/**' ':(exclude)CHANGELOG*' ':(exclude)docs/runbooks/adopt-terraform.md' ':(exclude).talismanrc' ':(exclude)spec/tooling/sam_tooling_mentions_spec.rb' ':(exclude)spec/workflows/cd_terraform_deploy_spec.rb' ':(exclude)spec/workflows/ci_release_zip_spec.rb' ':(exclude)spec/perf/cloudwatch_init_duration_spec.rb' ':(exclude)spec/docs/remove_sam_docs_spec.rb'` and verify it prints nothing.
- [x] 6.7 Run `openspec validate remove-sam --strict` and `openspec validate --all --strict`, and verify both pass.

## Workflow follow-up

- Archive the change after review. `.openspec.yaml` sets
  `retire_capabilities: true`, so archive deletes
  `openspec/specs/stack-retention/spec.md` (design.md D8).
- The archive goes on this branch after the implementation commit and in the
  same pull request, so greeter-docs never sees the REMOVED requirements
  without tests.
