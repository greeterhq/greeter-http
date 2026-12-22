# Tasks

The merge, the apply and the measurement happen after this change is archived, so
they are in design.md (D4 to D6) and not here. Nothing here edits `prod.tfvars`, a
file in `infra/terraform/inventory/` or `infra/terraform/shared/`, `bin/`,
`policy/`, a workflow, `spec/` or `features/`. The agent runs no `aws`,
`terraform plan`, `terraform apply`, `terraform import`, `sam`, `gh` or `pinact`,
does not edit `.talismanrc`, and does not commit. It may run `terraform fmt`,
`terraform init -backend=false -lockfile=readonly -input=false` (always with
`-lockfile=readonly`, design.md S3), `terraform validate` and `terraform test`.
Terraform tests are protected by the test guard like `spec/`: the user opens it
for 1.1 and the agent does not touch it.

## 1. Red tests

- [x] 1.1 In `infra/terraform/greeter-http/tests/function-configuration-matches-the-inventory.tftest.hcl`
  change the memory assertion as in design.md D2: 512 when `var.environment` is
  `stage`, and 256 equal to the inventory's `function.MemorySize` when it is
  `prod`; change its `error_message` to match. Change nothing else in the file, in
  any other test file, or in `spec/infra/terraform_tests_spec.rb`: the example
  tagged `every-module-input-reproduces-the-live-value` /
  `function-configuration-matches-the-inventory` already traces the scenario.
  Verify: `git diff --stat` lists only this file, and `git diff` of it changes
  one `condition` and one `error_message` line. The prod branch of the new
  condition keeps both comparisons, `== 256` and equality with
  `jsondecode(...).function.MemorySize`, so a stray 512 in prod fails the test
  (design.md S6).
- [x] 1.2 Show the red run fails for stage only, for the right reason, with the
  output redirected to a file under `/tmp` and read from there: run
  `terraform -chdir=infra/terraform/greeter-http init -backend=false -lockfile=readonly -input=false`,
  then `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb -e 'uses the inventory function configuration'`.
  Expected: the example fails, its failure hash has the key `stage` and no other
  key, and the message is the new `error_message` about 512 (an expectation
  failure, not a syntax error). `terraform test -var-file=prod.tfvars -filter=tests/function-configuration-matches-the-inventory.tftest.hcl`
  passes.

## 2. Implementation

- [ ] 2.1 In `infra/terraform/greeter-http/stage.tfvars` set
  `function_memory_size = 512` with a short comment on the line above that names
  #73 and says the value differs from the inventory (design.md D1). Run
  `terraform fmt` on the file and keep what it prints. Verify: the example of 1.2
  now passes for both environments, and `git diff` of `stage.tfvars` shows the
  value, the comment and any realignment `terraform fmt` made, and nothing else.
- [ ] 2.2 Correct the comments that would become false (design.md D3): the header
  of `stage.tfvars`, the header of `main.tf`, the header of `variables.tf` and the
  description of `variable "function_memory_size"`. First list the candidates with
  `git grep -n -i -E 'live|inventory|256' -- infra/terraform/greeter-http/main.tf infra/terraform/greeter-http/variables.tf infra/terraform/greeter-http/stage.tfvars`
  and change only a comment or description that the 512 makes false, and the
  `error_message` already changed in 1.1. Leave `prod.tfvars` alone. Verify:
  `terraform fmt -check -recursive infra/terraform/greeter-http` and
  `terraform -chdir=infra/terraform/greeter-http validate` (after
  `init -backend=false -lockfile=readonly -input=false`, never a bare `init`, which can
  rewrite the lock file; design.md S3) exit 0, and
  `git diff --stat main -- . ':(exclude)openspec' ':(exclude).talismanrc'` lists
  `stage.tfvars`, `main.tf`, `variables.tf` and the test file only.

## 3. Security

- [ ] 3.1 Check that no permission changes. `git diff --stat main` shows no file
  under `infra/terraform/shared/`, `infra/terraform/inventory/` or `policy/`, no
  `prod.tfvars`, and no workflow. Read `infra/terraform/shared/policies/cd-deploy-stage.json`
  and confirm that the statement `LambdaDeploy` still lists
  `lambda:UpdateFunctionConfiguration` on the stage function's ARN and that the
  statements `KmsForLambda` and `KmsGrantForLambda` are present, so the apply does
  not fail at a missing permission (apply-on-merge design.md D9). If one is missing,
  stop and tell the user: the fix is an IAM change in `infra/terraform/shared`, in
  its own change (design.md S1).
- [ ] 3.2 Check that nothing sensitive is added (design.md S4). Run
  `git diff main -- . ':(exclude)openspec' ':(exclude).talismanrc'` (design.md names
  some of these words itself) through a search for an email address, `ghp_`, `github_pat_`, `AKIA`, `REPORT`,
  `RequestId`, `TraceId`, and any 12-digit number or ARN on a line the diff adds;
  the only matches allowed are none. The diff adds a value, comments and test text
  only. Check that `git check-ignore tmp/x.rb`
  reports `tmp/` as ignored, so the one-off load script of design.md D4 cannot be
  committed by accident.
- [ ] 3.3 Check the load rules in design.md D4 against `perf/load.rb`: it sends
  `X-Greeter-Synthetic: true` on every request (`git grep -n 'X-Greeter-Synthetic' perf/load.rb`),
  and the planned rate of 20 requests a second is below the stage throttle rate in
  `stage.tfvars` (`throttle_rate = 25`). Verify: both commands print what this task
  says. The other load rules of design.md S2 (the stage base URL and function name,
  the explicit profile and account check) belong to the one-off script, which is
  not committed, and are checked at measurement.
- [ ] 3.4 Check that stage's reach is unchanged (design.md S5 and S6). Run
  `git diff -U0 main -- infra/terraform/greeter-http/stage.tfvars` and read every
  line it adds or removes: they are the `function_memory_size` line, comment lines
  and any alignment `terraform fmt` made to the lines around it, and nothing for
  `throttle_burst`, `throttle_rate`, `function_timeout`, `function_layers`,
  `function_environment`, `function_managed_policy_arns` or any name or id. Check
  that `git diff main -- infra/terraform/greeter-http/prod.tfvars` is empty. If the
  throttle or any other value changed, stop and tell the user.
- [ ] 3.5 Check that the lock file is untouched (design.md S3).
  `git status --short` and `git diff --stat main` list no `.terraform.lock.hcl`, and
  no file under `.terraform/` is tracked. If the lock file changed, restore it with
  `git checkout -- infra/terraform/greeter-http/.terraform.lock.hcl` and redo the
  `init` with `-lockfile=readonly`.

## 4. Verify and docs

Do not read the full-suite hook output. Redirect each command's output to a file
under `/tmp` and read the exit code and the summary line from the file.

- [ ] 4.1 `bundle exec rspec` (the whole suite) passes.
- [ ] 4.2 `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` passes: the
  tagged Terraform specs run each test file for stage and prod, with no AWS
  credentials.
- [ ] 4.3 `bundle exec cucumber` passes.
- [ ] 4.4 `bundle exec rubocop` is clean.
- [ ] 4.5 `bin/tf-check` exits 0.
- [ ] 4.6 `openspec validate measure-memory-size --strict` passes. There is no
  `sam validate`: SAM was removed in `remove-sam`.
- [ ] 4.7 `git diff --stat` and `git status --short` show only the changed files
  named in 1.1 and 2.1 to 2.2, and this change's directory.

## Workflow follow-up

- After the checks pass, archive the change on this branch, in the same pull
  request, before it merges (`openspec archive measure-memory-size`).
- The baseline measurement, the merge, the apply, the 512 measurement and the
  decision follow design.md D4 to D6. The user runs them; the result goes into ADR
  0003 in a later change.
