# Tasks

No task runs a command that reaches AWS, `sam`, `gh`, or `terraform init`,
`plan`, `apply` or `import` against a backend. The agent may run `rspec`,
`rubocop`, `terraform fmt`, `terraform init -backend=false`,
`terraform validate` and `terraform test`. Writing files under `spec/` and
`infra/terraform/greeter-http/tests/` needs the user to open the test guard
first. The agent does not commit. After the merge the user approves prod, runs
the drift check and handles any failed apply.

## 1. Red tests

The user opens the test guard first. Files: the new
`infra/terraform/greeter-http/tests/the-default-tags-are-service-and-environment.tftest.hcl`,
`spec/infra/terraform_tests_spec.rb` and `spec/infra/terraform_root_spec.rb`.
Every existing example keeps its tags. `spec/trace_check_spec.rb` can fail
between the commit that adds this change's spec delta and the commit of these
red tests, because the new scenarios have no tagged example until then.

- [x] 1.1 Write the Terraform test (design.md D3). It declares
  `mock_provider "aws"` and `mock_provider "archive"`, the `variables` block and
  every `override_resource` block of `tags-match-the-inventory.tftest.hcl`, and
  one `run` with `command = plan`. The first lines are
  `# Requirement: Every taggable resource carries the Service and Environment tags`
  and `# Scenario: The default tags are Service and Environment`, with the two
  `terraform test -var-file=... -filter=...` lines as in the other tests. Its
  assertions on `local.default_tags`: exactly the keys `Service` and
  `Environment`; `Service` is `greeter-http`; `Environment` equals
  `var.environment`; `var.stack_name` equals
  `greeter-http-<the Environment value>`; neither key is in `var.function_tags`
  or `var.api_tags`. Every assertion has its own `error_message`.
- [x] 1.2 In `spec/infra/terraform_tests_spec.rb`, in the existing `describe`,
  add one example with
  `requirement: 'every-taggable-resource-carries-the-service-and-environment-tags'`
  and `scenario: 'the-default-tags-are-service-and-environment'` that expects
  `failures('the-default-tags-are-service-and-environment')` to eq `{}`.
- [x] 1.3 In `spec/infra/terraform_root_spec.rb`, add two tagged examples with
  `requirement: 'every-taggable-resource-carries-the-service-and-environment-tags'`
  (the `requirement:` and `scenario:` values are string literals next to each
  other, as in the existing examples):
  - `scenario: 'the-provider-applies-the-default-tags'`: the root's text has
    exactly one `provider "aws"` block, exactly one `default_tags` block inside
    it, and the block's `tags` attribute is `local.default_tags`.
  - `scenario: 'the-shared-root-sets-no-default-tags'`: no `provider` block of
    `infra/terraform/shared/*.tf` holds a `default_tags` block. The shared
    root's files must exist, as in the other examples.
  Match a block, not the word: both `providers.tf` comments contain
  `default_tags`, so count only lines that open a block
  (`^\s*default_tags\s*\{`).
- [x] 1.4 In the same file, add a `describe 'the default tags failure path, on
  text copies'` with untagged examples that run the same helper methods on text
  copies and show that each is reported: no `default_tags` block; a hard-coded
  map (`tags = { Service = "greeter-http" }`) instead of `local.default_tags`; a
  second `provider "aws"` block; and, for the shared root, a `default_tags` block
  in a `provider` block. Add one example that the expected text has no problem.
- [x] 1.5 Run `bundle exec rubocop spec/` (no offenses) and
  `bundle exec rspec spec/infra/terraform_root_spec.rb`. Run
  `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb --tag scenario:the-default-tags-are-service-and-environment`
  and check that it reports 1 example, not 0 (`-e` matches descriptions, not
  tags, so it would select none). Verify, with the output in a file,
  exactly which examples are red and that each fails for the right reason:
  - Red: the tagged example of `the-provider-applies-the-default-tags`
    (an expectation failure: no `default_tags` block in the `aws` provider), and
    the Terraform example of `the-default-tags-are-service-and-environment`, for
    `stage` and `prod` (Terraform's error `Reference to undeclared local value`
    for `local.default_tags`, not a syntax error). The Terraform example runs
    only with `GREETER_TERRAFORM_TESTS=1`; without it it is excluded and not
    counted. `bin/tf-check` and the CI job "Terraform" are red from here to
    task 2.
  - Already passing: the tagged example of `the-shared-root-sets-no-default-tags`
    (it guards a later change) and every untagged failure-path example (they
    show the check can fail on a text copy).

## 2. providers.tf

- [ ] 2.1 In `infra/terraform/greeter-http/providers.tf` make the change of
  design.md D1: the local `default_tags`, the `default_tags` block in the one
  `aws` provider, `region` and `allowed_account_ids` kept, and the comment "No
  default_tags: ..." replaced by one that is true now. Change no other file in
  the root, in `infra/terraform/shared`, in a module, a tfvars file or an
  inventory. Verify the examples of task 1 pass:
  `bundle exec rspec spec/infra/terraform_root_spec.rb`, and
  `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb`
  (both tfvars files), and `terraform fmt -check infra/terraform/greeter-http`.

## 3. Runbook

- [ ] 3.1 In `docs/runbooks/adopt-terraform.md`, section "Apply on merge",
  paragraph "Releases." (it keeps starting with `Releases.` and keeps every
  existing sentence): name tags as another case of an infrastructure change that
  an older release tag lacks. A tag cut before the merge of `default-tags`
  (`v0.5.35` or older) has a root without the tags, so its CD plan would remove
  them and fail the release gate with `apply from main first (runbook)`, and the
  function with the `settings change ...` line; nothing is applied, and the way
  out is a new tag cut from a commit that holds the merge. Add after that
  paragraph a short paragraph (design.md D7): a third tag key needs the CD
  policies changed and applied first, and removing a key fails at the apply
  because neither CD role has an untag permission, so it needs its own change
  that decides who removes the tag.
- [ ] 3.2 In "Apply a change to the CD policies", correct the sentences that
  hold `default-tags` back, because that apply has succeeded: the sentence in
  the introduction that says `default-tags` needs it, the paragraph "Do not
  merge `default-tags` before this apply has succeeded", "After this step
  succeeds, `default-tags` may merge" in step 3 and "and `default-tags` must stay
  unmerged" in its failure line. Say instead what stays true for any later
  change: a Terraform change that needs a new CD permission must not merge before
  the policy apply, because it fails at its own apply. Remove no command, and keep
  every "Check" and "If it fails" line. Verify `bundle exec rspec spec/docs`
  passes.
- [ ] 3.3 In "Roll back prod", step 3, after the sentence that explains the
  line `settings change only through apply on merge (runbook)`, add one sentence:
  lines that end `apply from main first (runbook)` have the same cause when the
  root at `<failed>` lacks another infrastructure change that was merged and
  applied after that release, such as the tags of `default-tags`, and the same
  way out. Keep every existing sentence and command. Verify
  `bundle exec rspec spec/docs` passes.

## 4. Verify and docs

- [ ] 4.1 Run `env -u APPLY_WORKFLOW -u GREETER_BASE_URL -u DYNAMODB_ENDPOINT -u CI_WORKFLOW bundle exec rspec`
  and verify 0 failures. An empty `DYNAMODB_ENDPOINT=` is not the same as unset:
  it turns the integration examples on.
- [ ] 4.2 Run `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` and
  verify that the Terraform tests of both roots (`greeter-http`, for stage and
  prod, and `shared`) pass.
- [ ] 4.3 Run `bundle exec rubocop` and verify no offenses.
- [ ] 4.4 Run `terraform fmt -check -recursive infra/terraform` and verify exit 0.
- [ ] 4.5 Run `openspec validate default-tags --strict --no-interactive` and
  `openspec validate --all --strict`, and verify both pass.

Before the merge (the user): read the plan comment of the pull request for stage
and for prod (design.md D4). It must show `plan-check: import 0, add 0, change
21, destroy 0` and 21 lines `update tags_all`, with at most
`(known after apply)` attributes of the function. Check also that no SCP,
permission boundary or other policy in the account uses `Service` or
`Environment` as a tag condition (design.md S3).

After the merge (the user, not the agent): approve prod only after the stage
apply has succeeded. Then run `drift.yml` by hand and check that both
environments show no change. If the stage apply fails with `AccessDenied`,
follow design.md D5.
