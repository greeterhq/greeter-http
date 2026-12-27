# Tasks

No task runs a command that reaches AWS, `sam`, `gh`, or `terraform init`,
`plan`, `apply` or `import` against a backend. The agent may run `rspec`,
`rubocop`, `terraform fmt`, `terraform init -backend=false` and
`terraform validate`. Writing files under `spec/` needs the user to open the
test guard first. No task commits, applies the shared root, cuts a release or
moves greeter-http to greeter-infra-modules v0.2.0.

## 1. Red tests

Files: `spec/support/cd_deploy_policy_check.rb` and
`spec/infra/cd_deploy_policy_spec.rb` (design.md D6). Every existing example
keeps its `requirement:` and `scenario:` slugs. `spec/trace_check_spec.rb` can
fail between the commit that adds this change's spec delta and the commit of
these red tests, because the new scenario has no tagged example until then.

- [ ] 1.1 In `spec/support/cd_deploy_policy_check.rb`: add `iam:PutRolePolicy` to
  `WRITES` and `ALLOWED_FORBIDDEN`. Add `CANARY_SID`, `CANARY_ACTION`,
  `IAM_WRITES_BESIDES_CANARY` and `expected_canary_statement(environment)`. Add a
  method `canary_role_policy(environment, policy = policy(environment))` that
  returns the problems of the new scenario, each naming the file, the Sid and the
  wrong item: the statement missing, occurring more than once, an Effect other
  than `Allow`, an extra, missing or repeated action or resource (a wildcard,
  the function role and the other environment's canary role included), any
  `Condition`, another statement that names `iam:PutRolePolicy`, and another
  statement with an IAM write other than `iam:PassRole` and `iam:TagRole`.
  It never raises, also when the statement or the whole policy is missing.
- [ ] 1.2 In `spec/infra/cd_deploy_policy_spec.rb`, add one tagged example for
  the scenario `role-policy-writes-are-limited-to-its-own-canary-role` (the
  requirement slug of the existing examples), on both real files, with
  `expect(problems(:canary_role_policy)).to eq([])`. Keep the tags of all existing
  examples.
- [ ] 1.3 In the same file, add a `describe` with untagged failure examples on
  copies of an expected policy, each case checked on its own for both
  environments, each expecting exactly one message that names the file, the Sid
  and the wrong item: statement missing (also for the policy `{}`, without
  raising), statement twice, Effect `Deny`, the function role added, the other
  environment's canary role added, Resource `"*"` added, an extra action, a
  `Condition`, `iam:PutRolePolicy` in another statement, `iam:*` in another
  statement, and
  `iam:AttachRolePolicy`, `iam:UpdateAssumeRolePolicy` and `iam:DeleteRolePolicy`
  each in another statement. Add one example that the expected content has no
  problem.
- [ ] 1.4 Run `bundle exec rubocop spec/` (no offenses) and `bundle exec rspec
  spec/infra/cd_deploy_policy_spec.rb`, output redirected to a file. Verify that
  exactly one example fails, the tagged one, with an expectation failure that
  names `statement PutCanaryRolePolicy is missing` for both
  `cd-deploy-prod.json` and `cd-deploy-stage.json` (not a `NameError` or syntax
  error). Every existing example, every failure-path example and the example on
  the expected content pass already.

## 2. The CD policies

- [ ] 2.1 In `infra/terraform/shared/policies/cd-deploy-stage.json` and
  `cd-deploy-prod.json`, add the statement `PutCanaryRolePolicy` of design.md D1
  directly after `IamRead`, with the canary role ARN of each file's inventory.
  Change no other statement. Verify `bundle exec rspec spec/infra` passes, that
  each file has fewer than 10,240 characters without whitespace (8,831 for stage
  and 8,789 for prod), and that `git diff` of each file shows only this
  statement.

## 3. Policy README

- [ ] 3.1 In `infra/terraform/shared/policies/README.md` (design.md D5): add the
  row `PutCanaryRolePolicy` after `IamRead` in the Sid table of "The CD deploy
  policies". Correct the paragraph that says the role changes no other attribute
  and that every other change to the canary is made by the user from main, and
  state the residual risk of design.md S1. Adjust the `PassFunctionRole` row
  ("CD never updates the canary") and the `spec/infra/cd_deploy_policy_spec.rb`
  row of "How the policy files are checked". Verify
  `git grep -n 'PutCanaryRolePolicy' -- infra/terraform/shared/policies/README.md`
  finds the table row.

## 4. Runbook

- [ ] 4.1 In `docs/runbooks/adopt-terraform.md`, "Apply a change to the CD
  policies" (design.md D5): make `canary-role-policy-permission` the current
  example. The plan is still `0 to add, 2 to change, 0 to destroy`, and step 2
  says each diff only adds the statement `PutCanaryRolePolicy`. Keep the
  `tag-permissions` and `read-composite-alarms` notes that are still needed, mark
  step 4 as specific to `read-composite-alarms`, and say that the change moving
  greeter-http to greeter-infra-modules v0.2.0 must not merge before the apply of
  step 3 succeeds. Give every step a "Check" and an "If it fails" line, keep every
  file under `tmp/`, and keep every command that an existing test checks. Verify
  `bundle exec rspec spec/docs` passes.

## 5. Verify and docs

- [ ] 5.1 Run `bin/agent-stop-check`, output redirected to a file, and verify it
  reports no failure and no `Guard:` line.
- [ ] 5.2 Run `bundle exec rubocop` and verify no offenses.
- [ ] 5.3 Run `terraform fmt -check -recursive infra/terraform/shared` and
  verify exit 0.
- [ ] 5.4 Run `openspec validate canary-role-policy-permission --strict
  --no-interactive` and `openspec validate --all --strict`, and verify both pass.

## After the merge (the user, not the agent)

Apply the shared root from `main` as the runbook says ("Apply a change to the CD
policies"): plan, review the two diffs by eye, apply. Only after the apply
succeeds may the change that moves greeter-http to greeter-infra-modules v0.2.0
merge.

Rollback: revert this change on `main`, then run the same shared root apply.
