# Tasks

No task runs a command that reaches AWS, `sam`, `gh`, or `terraform init`,
`plan`, `apply` or `import` against a backend. The agent may run `rspec`,
`rubocop`, `terraform fmt`, `terraform init -backend=false` and
`terraform validate`. Writing files under `spec/` needs the user to open the
test guard first. The user applies the shared root after the merge.

## 1. Red tests

Files: `spec/support/cd_deploy_policy_check.rb` and
`spec/infra/cd_deploy_policy_spec.rb`, and `spec/support/slo_iam_check.rb` and
`spec/infra/slo_iam_spec.rb` (design.md Context). Every existing example keeps its `requirement:` and
`scenario:` slugs. `spec/trace_check_spec.rb` can fail between the commit that
adds this change's spec delta and the commit of these red tests, because the new
scenarios have no tagged example until then.

- [x] 1.1 In `spec/support/cd_deploy_policy_check.rb` (design.md D1 to D4, D7):
  add `TAG_ACTIONS`, `TAG_KEYS` and the conditions. Add a method
  `tag_scope(environment, policy = policy(environment))` that returns problems
  for: a statement `TagOwnResources`, `TagApiPatch` or `TagApi` that is missing,
  occurs more than once or has an Effect other than `Allow`; any action or resource that is
  not exactly the expected one (the 19 ARNs, the API and stage ARNs, the two
  plain `/tags/` ARNs); a wildcard resource; an ARN of the other environment; a
  `/tags/` ARN in URL-encoded form. Add a method `tag_conditions(environment,
  policy = ...)` for: a missing statement; either condition missing, or any other
  condition; a third tag key; any other statement that allows a tag action,
  `apigateway:PATCH` or `apigateway:POST`. Add a method `untag(environment,
  policy = ...)` for an action starting with `Untag`, `s3:PutBucketTagging`, and
  an `apigateway:` action other than GET, PATCH and POST. Add a method
  `size(environment, text = ...)`, where `text` is the file's content, for
  10,240 or more characters without whitespace.
  Extend `WRITES` with the nine tag actions, `apigateway:PATCH` and
  `apigateway:POST`, and `allowed_resources` with the stage ARN and the two
  `/tags/` ARNs, so `lambda_updates` and `foreign_names` accept exactly these.
- [x] 1.2 In `spec/infra/cd_deploy_policy_spec.rb`, add one tagged example per
  new scenario, on both real files, each `expect(problems(...)).to eq([])`, in this order with
  `tag_scope`, `tag_conditions`, `untag` and `size`:
  `every-taggable-resource-of-the-environment-can-be-tagged`,
  `tag-writes-are-limited-to-the-two-tag-keys`,
  `no-untag-action-and-no-s3-putbuckettagging` and
  `each-policy-stays-under-the-iam-size-limit`, all with
  `requirement: 'each-cd-role-can-tag-only-its-own-environment-s-resources-with-service-and-environment'`.
  Keep the tags of the existing examples. Add a `describe 'the failure path, on
  copies of the expected content'` with untagged examples that build an expected
  policy and show that the right method names the file, the Sid and the item
  (`size`: the file and the count) for: a missing resource, a statement that
  occurs twice, a text of 10,240 characters, a resource of the other environment, a `/tags/` ARN
  in URL-encoded form, a wildcard resource, the `ForAllValues` condition
  missing, the `Null` condition missing, a third tag key, an untag action
  (`lambda:UntagResource`) and `s3:PutBucketTagging`. Add one example that the
  expected content itself has no problem.
- [x] 1.3 In `spec/support/slo_iam_check.rb`: let `other_cloudwatch` accept the
  Sid `TagOwnResources` only for exactly the action `cloudwatch:TagResource` and
  report any other `cloudwatch:` action in it. In `spec/infra/slo_iam_spec.rb`
  keep every example and add one untagged failure example: `other_cloudwatch`
  accepts a `TagOwnResources` statement with `cloudwatch:TagResource`, and reports
  `cloudwatch:PutMetricAlarm` in it and `cloudwatch:TagResource` in any other Sid.
- [x] 1.4 Run `bundle exec rubocop spec/` (no offenses) and `bundle exec rspec
  spec/infra`. Verify that exactly two examples fail, the tagged examples of
  `every-taggable-resource-of-the-environment-can-be-tagged` and
  `tag-writes-are-limited-to-the-two-tag-keys`, each with an expectation failure
  that names the missing `TagOwnResources`, `TagApiPatch` and `TagApi` statements
  in both files (not a `NameError` or syntax error). The tagged examples for
  untag actions and the size limit, and the failure path examples, pass already.

## 2. The CD policies

- [x] 2.1 In `infra/terraform/shared/policies/cd-deploy-stage.json` and
  `cd-deploy-prod.json`, add the statements `TagOwnResources`, `TagApiPatch` and
  `TagApi` of design.md D1 to D4 after `CanaryRead`, with the ARNs of each
  file's inventory. Change no other statement. Verify `bundle exec rspec
  spec/infra` passes, that each file has fewer than 10,240 characters without
  whitespace, and that `git diff` of each file shows only the three statements.

## 3. Policy README

- [x] 3.1 In `infra/terraform/shared/policies/README.md`: add the rows
  `TagOwnResources`, `TagApiPatch` and `TagApi` to the Sid table of "The CD
  deploy policies", with the conditions and why `apigateway:PATCH` needs the
  `Null` condition (design.md D4, S2). Correct the sentences that say the role
  "cannot create, change or delete any other resource" and that alarms, the
  canary and the table are changed from main: say the role may write the tags
  `Service` and `Environment` on its environment's resources and nothing else.
  Correct "the only delete in the policy" and the list of `spec/infra`
  checks if they no longer hold. Verify `git grep -n 'TagOwnResources' --
  infra/terraform/shared/policies/README.md` finds the table row.

## 4. Runbook

- [x] 4.1 In `docs/runbooks/adopt-terraform.md`, "Apply a change to the CD
  policies": make the introduction and steps 1 to 3 correct for any CD policy
  change, with `tag-permissions` as the current example (step 2 names the three
  added statements and the unchanged `0 to add, 2 to change, 0 to destroy`;
  step 3's rollback stays). Mark step 4 (`gh run rerun ...`) as specific to
  `read-composite-alarms`. Add that `default-tags` must not merge before this
  apply. Give every step a "Check" and an "If it fails" line, and keep every
  file under `tmp/`. Do not remove a command that an existing test checks. Verify
  `bundle exec rspec spec/docs` passes.

## 5. Verify and docs

- [x] 5.1 Run `bundle exec rspec` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT`
  unset and verify 0 failures.
- [x] 5.2 Run `bundle exec rubocop` and verify no offenses.
- [x] 5.3 Run `terraform fmt -check -recursive infra/terraform/shared` and
  verify exit 0.
- [x] 5.4 Run `openspec validate tag-permissions --strict --no-interactive` and
  `openspec validate --all --strict`, and verify both pass.

After the merge (the user, not the agent): apply the shared root from `main`
as the runbook says, and only then merge `default-tags`.
