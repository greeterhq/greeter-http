# Tasks

No task runs a command that reaches AWS. The agent may run only `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`,
tflint, checkov and `bin/tf-check`. Writing files under `spec/` and
`infra/terraform/shared/tests/` needs the user to open the test guard first.
The user applies the shared root and re-runs CD.

## 1. Red tests

Files: `spec/support/cd_deploy_policy_check.rb` and
`spec/support/slo_iam_check.rb`, used by the existing examples of
`spec/infra/cd_deploy_policy_spec.rb` and `spec/infra/slo_iam_spec.rb`, whose
`requirement:` and `scenario:` slugs stay as they are. No file under
`infra/terraform/shared/tests/` changes (design.md Context).

- [x] 1.1 In `spec/support/cd_deploy_policy_check.rb` (design.md D2): set `READS[:alarm]` to `cloudwatch:ListTagsForResource` only; add to `reads` a check that each policy has exactly one statement `CloudWatchDescribeAlarms` with exactly the action `cloudwatch:DescribeAlarms` and exactly the resource `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`, and that no other statement names `cloudwatch:DescribeAlarms`; and make `foreign_names` exempt only a statement that matches that Sid, action and resource exactly. Verify that the example "lets each CD role read every resource of its own environment and name no other" fails with an expectation failure naming the missing `CloudWatchDescribeAlarms` statement and `DescribeAlarms` in `CloudWatchAlarms`, for both files.
- [x] 1.2 In `spec/support/slo_iam_check.rb`: remove `cloudwatch:DescribeAlarms` from `ALARM_ACTIONS`; add a golden `CloudWatchDescribeAlarms` statement (Effect `Allow`, exactly `cloudwatch:DescribeAlarms`, exactly `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`) to `golden_cd_statements` and its Sid to `SLO_SIDS`; and add a check that the real statement equals it. In `spec/infra/slo_iam_spec.rb`, rename the example "gives CloudWatchAlarms the two read actions on exactly its environment's nine alarms" so it names `ListTagsForResource` on the nine alarms and `DescribeAlarms` on `alarm:*`, keeping its metadata. Verify that the renamed example fails with an expectation failure for both files, and that "finds no problem in the expected content itself" still passes.
- [x] 1.3 Run `bundle exec rubocop spec/` and verify no offenses. Run `bundle exec rspec` and verify that the only failures are in `spec/infra/cd_deploy_policy_spec.rb` and `spec/infra/slo_iam_spec.rb`, every one an expectation failure.

## 2. The CD policies

- [x] 2.1 In `infra/terraform/shared/policies/cd-deploy-stage.json` and `cd-deploy-prod.json`, remove `cloudwatch:DescribeAlarms` from `CloudWatchAlarms` and add the statement `CloudWatchDescribeAlarms` of design.md D1 right after it. Change no other statement. Verify `spec/infra/cd_deploy_policy_spec.rb` and `spec/infra/slo_iam_spec.rb` pass, and that `git diff` of each file shows only those two edits.

## 3. Docs

- [x] 3.1 In `infra/terraform/shared/policies/README.md`: add `CloudWatchDescribeAlarms` to the Sid table, with the reason (CloudTrail records the denial on `alarm:*`, design.md R1); change `CloudWatchAlarms` to "the tags of the environment's nine alarms"; reword "no statement in `cd-deploy-stage.json` names a prod ARN" so it names this one read-only exception; and change "If a deploy fails with AccessDenied" to scope a fix to the exact ARN unless CloudTrail shows the denial on a wildcard resource, and to say the simulator is not evidence for `cloudwatch:DescribeAlarms`. Verify `git grep -n 'CloudWatchDescribeAlarms' -- infra/terraform/shared/policies/README.md` finds the table row.
- [x] 3.2 In `docs/runbooks/adopt-terraform.md`, "Adopt the shared roles" step 6: say that the simulator wrongly reports `allowed` for `cloudwatch:DescribeAlarms`, so it is not evidence for that action, and that CloudTrail is. Verify `spec/docs/adopt_terraform_docs_spec.rb` and `spec/docs/deploy_with_terraform_docs_spec.rb` pass.
- [x] 3.3 Add to the runbook a note, after "Adopt the shared roles", that the user applies this policy change: plan the shared root from `main` with `TFS`, review the plan by eye because `bin/tf-plan-check --shared` accepts only the adoption plan (its only changes must be the `policy` of the two CD role policies), apply it, then re-run CD for v0.5.33. Give each numbered step a "Check" line and an "If it fails" line, and keep every file under `tmp/`. Verify the runbook doc specs of 3.2 pass.

## 4. Verify and docs

- [x] 4.1 Run `bundle exec rspec` and `GREETER_TERRAFORM_TESTS=1 bundle exec rspec --tag terraform` with `GREETER_BASE_URL` and `DYNAMODB_ENDPOINT` unset, and verify 0 failures.
- [x] 4.2 Run `bundle exec cucumber` with `GREETER_BASE_URL` unset and verify that every scenario passes or is a skipped `@smoke` scenario.
- [x] 4.3 Run `bundle exec rubocop` and verify no offenses.
- [x] 4.4 Run `bin/tf-check` without AWS credentials and verify exit 0, and that checkov on `infra/terraform/shared` reports no finding it did not report before this change.
- [x] 4.5 Run `openspec validate read-composite-alarms --strict` and `openspec validate --all --strict`, and verify both pass.
