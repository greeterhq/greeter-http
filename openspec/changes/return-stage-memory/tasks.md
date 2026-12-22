# Tasks

The merge, the apply and closing issue #73 happen after this change is archived, so
they are in design.md D6 and not here. Nothing here edits `prod.tfvars`, a file in
`infra/terraform/inventory/` or `infra/terraform/shared/`, a workflow, `bin/`,
`policy/`, `lib/`, `spec/`, `features/`, the lock file or an archived change. The
agent runs no `aws`, `terraform plan`, `terraform apply`, `terraform import`, `sam`,
`gh` or `pinact`, does not edit `.talismanrc`, and does not commit. It may run
`terraform fmt`, `terraform init -backend=false -lockfile=readonly -input=false`
(every `init` uses exactly these flags, design.md Security considerations),
`terraform validate` and `terraform test`. Terraform tests are protected by the test
guard like `spec/`: the user opens it for 1.1 and the agent does not touch it.

## 1. Red tests

- [x] 1.1 First check that nothing but #117 changed these files since commit 3cc1869
  (design.md S3): `git diff --stat 0b31991 main -- infra/terraform/greeter-http docs/adr`
  must print nothing. If it prints a file, stop and tell the user: a restore from 3cc1869
  would revert that change too. Then restore the memory condition and its `error_message` in
  `infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`
  exactly as at commit 3cc1869 (design.md D2):
  `git restore --source=3cc1869 --worktree -- infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`.
  Add no RSpec example and change no other test file. Verify:
  `git diff 3cc1869 -- infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`
  is empty, `git diff --stat` lists only this file, and `terraform fmt -check` on it
  exits 0.
- [x] 1.2 Show the red run fails for stage only, for the right reason, with the output
  redirected to a file under `/tmp` and read from there: run
  `terraform -chdir=infra/terraform/greeter-http init -backend=false -lockfile=readonly -input=false`,
  then `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb -e 'uses the inventory function configuration'`.
  Expected: the example fails, its failure hash has the key `stage` and no other key,
  and the message is `function_memory_size must be 256, the inventory function memory.` (an expectation failure, not a syntax error).
  `terraform -chdir=infra/terraform/greeter-http test -var-file=prod.tfvars -filter=tests/function-configuration-matches-the-inventory.tftest.hcl`
  passes.

## 2. Implementation

- [x] 2.1 In `infra/terraform/greeter-http/stage.tfvars` set `function_memory_size = 256`,
  remove the `# #73: ...` comment above it, and remove `function_memory_size (#73)` from
  the header so that its lines 2 to 3 read as in design.md D3, keeping
  `table_deletion_protection` as the exception. Run `terraform fmt` on the file and keep
  what it prints. Verify: the example of 1.2 now passes for both environments, and
  `git diff 3cc1869 -- infra/terraform/greeter-http/stage.tfvars` shows only the header
  lines about `table_deletion_protection`.
- [x] 2.2 Restore `infra/terraform/greeter-http/main.tf` and
  `infra/terraform/greeter-http/variables.tf` exactly as at commit 3cc1869, after
  repeating the check of 1.1 (`git diff --stat 0b31991 main -- infra/terraform/greeter-http docs/adr`
  prints nothing):
  `git restore --source=3cc1869 --worktree -- infra/terraform/greeter-http/main.tf infra/terraform/greeter-http/variables.tf`.
  Verify: `git diff 3cc1869 -- infra/terraform/greeter-http/main.tf infra/terraform/greeter-http/variables.tf`
  is empty, `terraform fmt -check -recursive infra/terraform/greeter-http` exits 0, and
  `terraform -chdir=infra/terraform/greeter-http validate` exits 0 (after
  `init -backend=false -lockfile=readonly -input=false`).
- [x] 2.3 In
  `docs/adr/0003-telemetry-port-and-backends.md`, replace only the sentence
  that starts "Follow-up (Phase 9):" with the sentence of design.md D4, and add the
  section "### Measured: memory 512 MB against 256 MB (#73)" of design.md D4 after
  "Accepted finding: cold-start regression" and before "## Consequences". Copy the text
  of design.md D4 and change nothing in it. Verify: `git diff --word-diff -- docs/adr/0003-telemetry-port-and-backends.md`
  shows that paragraph changed only in its last sentence, plus the added lines of the
  new section and nothing else, and
  `bundle exec rspec spec/docs/adr_0003_spec.rb spec/docs/adr_spec.rb` passes.

## 3. Security

- [x] 3.1 Check that no permission changes. `git diff --stat main -- . ':(exclude)openspec' ':(exclude).talismanrc'`
  lists only the five files of 1.1 and 2.1 to 2.3: the test file, `stage.tfvars`,
  `main.tf`, `variables.tf` and `docs/adr/0003-telemetry-port-and-backends.md`. It
  shows no file under
  `infra/terraform/shared/`, `infra/terraform/inventory/` or `policy/`, no
  `prod.tfvars`, no workflow and no lock file. Read
  `infra/terraform/shared/policies/cd-deploy-stage.json` and confirm that `LambdaDeploy`
  still lists `lambda:UpdateFunctionConfiguration` on the stage function's ARN and that
  `KmsForLambda` and `KmsGrantForLambda` are present. If one is missing, stop and tell
  the user: the fix is an IAM change in `infra/terraform/shared`, in its own change.
- [x] 3.2 Check that nothing sensitive is added to the public ADR or elsewhere. Run
  `git diff main -- . ':(exclude)openspec' ':(exclude).talismanrc'` through a search of
  the added lines for an email address, `ghp_`, `github_pat_`, `AKIA`, `RequestId`,
  `TraceId`, a line that starts with `REPORT ` after the diff's `+`, any 12-digit
  number, any ARN and the pattern `greeter-http-(stage|prod)-Greeter`; the only matches
  allowed are none. The prose "Lambda REPORT lines" in the new ADR text is expected and
  is not a raw REPORT line (design.md S2).
- [x] 3.3 Check that stage's and prod's reach is unchanged. `git diff -U0 3cc1869 -- infra/terraform/greeter-http/stage.tfvars`
  holds only the header lines about `table_deletion_protection`, and nothing for
  `throttle_burst`, `throttle_rate`, `function_timeout`, `function_layers`,
  `function_environment`, `function_managed_policy_arns` or any name or id.
  `git diff main -- infra/terraform/greeter-http/prod.tfvars` is empty. If any other
  value changed, stop and tell the user.
- [x] 3.4 Check that the lock file is untouched. `git status --short` and
  `git diff --stat main` list no `.terraform.lock.hcl`, and `git ls-files` lists no file
  under `.terraform/`. If the lock file changed, restore it with
  `git restore -- infra/terraform/greeter-http/.terraform.lock.hcl` and redo the `init`
  with `-backend=false -lockfile=readonly -input=false`.
- [x] 3.5 Check that the restore reverts #117 and nothing else (design.md S3). For
  each of `infra/terraform/greeter-http/main.tf`,
  `infra/terraform/greeter-http/variables.tf` and
  `infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`,
  the diff of the working tree against `main` is exactly the reverse of the diff that
  0b31991 made against 3cc1869:
  `diff <(git diff main -- <file>) <(git diff 0b31991 3cc1869 -- <file>)` prints nothing,
  with the output redirected to a file under `/tmp` and read from there. If it prints
  anything, stop and tell the user.

## 4. Verify and docs

Do not read the full-suite hook output. Redirect each command's output to a file under
`/tmp` and read the exit code and the summary line from the file.

- [x] 4.1 `bundle exec rspec` (the whole suite) passes.
- [x] 4.2 `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` passes: the
  tagged Terraform specs run each test file for stage and prod, with no AWS credentials.
- [x] 4.3 `bundle exec cucumber` passes.
- [x] 4.4 `bundle exec rubocop` is clean.
- [x] 4.5 `bin/tf-check` exits 0.
- [x] 4.6 `openspec validate return-stage-memory --strict` passes. There is no
  `sam validate`: SAM was removed in `remove-sam`.
- [x] 4.7 `git diff --stat` and `git status --short` show only the changed files named
  in 1.1 and 2.1 to 2.3, and this change's directory.

## Workflow follow-up

- After the checks pass, archive the change on this branch, in the same pull request,
  before it merges (`openspec archive return-stage-memory`).
- The merge, the apply and closing issue #73 follow design.md D6. The user does them.
