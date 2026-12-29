# Runbook: adopt greeter-http into Terraform

Moves `greeter-http-stage`, then `greeter-http-prod`, from its SAM stack to the
Terraform root `infra/terraform/greeter-http`, without creating or destroying
anything. The decision is in `docs/adr/0004-terraform-replaces-sam.md`.

You run every AWS and Terraform command in this runbook yourself, from the repo
root, with credentials for account 757721680185 in eu-west-2.

## Rules for every step

- Run every command from the repo root. Run Terraform only as
  `terraform -chdir=infra/terraform/greeter-http ...`, written `TF` below.
- Every file the cutover writes is under the repo's `tmp/` and is passed to
  Terraform as an absolute `$PWD` path:
  `tmp/lambda-<tag>.zip`, `tmp/<env>.tfplan`, `tmp/plan-<env>.json`,
  `tmp/<env>-before.json`, `tmp/<env>-after.json` and `tmp/<env>-watch.txt`.
  `tmp/` is ignored by git.
- Never write a plan file in `infra/terraform/greeter-http`. Always pass
  `-out="$PWD/tmp/<env>.tfplan"`.
- `<tag>` is the release the environment runs now: the `x-greeter-version` of
  its responses, with a leading `v`. Applying it uploads the same code.
- Stop at the first check that fails. Every step says how to stop and recover.
- `bin/availability-watch` is the one tool allowed to send traffic to prod, and
  only during the prod cutover: a malformed request that writes nothing, every 5
  seconds, with `X-Greeter-Synthetic: true`, for at most 3600 seconds. Every other
  tool still never targets prod.

## Before you start

1. Disable CD, so no tag deploys while a stack has no owner:
   `gh workflow disable cd.yml --repo greeterhq/greeter-http`.
   Push no tag until CD is enabled again after `deploy-with-terraform` has merged
   and the shared roles are applied.
   Check: `gh workflow list --repo greeterhq/greeter-http --all` shows `cd.yml` as disabled_manually.
   If it fails: do not go on. Nothing has changed yet.

2. Check the state bucket `greeterhq-tfstate-757721680185-eu-west-2`, which was
   created with the AWS CLI and is not managed by any code here:
   - `aws s3api get-bucket-versioning --bucket greeterhq-tfstate-757721680185-eu-west-2`
     shows `"Status": "Enabled"`.
   - `aws s3api get-public-access-block --bucket greeterhq-tfstate-757721680185-eu-west-2`
     shows `BlockPublicAcls`, `IgnorePublicAcls`, `BlockPublicPolicy` and
     `RestrictPublicBuckets` all `true`.
   - `aws s3api get-bucket-encryption --bucket greeterhq-tfstate-757721680185-eu-west-2`
     shows a default encryption rule.
   - `aws s3api get-bucket-policy --bucket greeterhq-tfstate-757721680185-eu-west-2`
     has a Deny statement on the condition `"aws:SecureTransport": "false"`.

   Check: all four outputs match.
   If it fails: stop. Fix the bucket with the AWS CLI first; Terraform has not run
   and no stack has changed.

3. Run the local checks: `bin/tf-check`.
   Check: it prints `tf-check: all checks passed`.
   If it fails: stop and fix the root. Nothing in AWS has changed.

## Rehearsal (both environments, nothing applied)

Do this once for each environment while both stacks still exist. It proves the
plan is imports plus only the updates on the allow-list (design.md D6: the
Lambda package, the canary zip and the import side effects, each with its exact
before and after value) before any stack is deleted.

1. Build the package of the release the environment runs:
   `bin/package-lambda <tag> "$PWD/tmp/lambda-<tag>.zip"`.
   Note the `source_code_hash` it prints.
   Check: it exits 0 and `tmp/lambda-<tag>.zip` exists.
   If it fails: stop. A checksum or missing-directory failure means the release
   asset is wrong; do not build the package any other way.

2. Plan against the environment's state:
   `TF init -reconfigure -backend-config=backend/<env>.hcl`, then
   `TF plan -var-file=<env>.tfvars -var "lambda_zip=$PWD/tmp/lambda-<tag>.zip" -out="$PWD/tmp/<env>.tfplan"`,
   then `TF show -json "$PWD/tmp/<env>.tfplan" > "$PWD/tmp/plan-<env>.json"`.
   Check: the plan succeeds.
   If it fails: stop. Read the error; a refused account means the wrong
   credentials. Nothing has changed.

3. Gate the plan: `bin/tf-plan-check "$PWD/tmp/plan-<env>.json"`.
   Check: it prints `plan-check: import 33, add 0, change 3, destroy 0` (the
   Lambda function, the canary and the API, each holding only allowed changes),
   exits 0, and its `lambda source_code_hash` equals the hash from step 1.
   If it fails: stop the whole cutover. Each line it prints names a resource and
   the attributes that would change; the fix belongs in the root or, if a module
   cannot avoid it, in a new module release. No stack has been deleted.

4. Never apply the rehearsal plan. Delete it:
   `rm -f "$PWD/tmp/<env>.tfplan" "$PWD/tmp/plan-<env>.json"`.
   Check: neither file exists.
   If it fails: delete them by hand; they hold the function's environment
   variables.

## Stage cutover

1. Build the stage package: `bin/package-lambda <tag> "$PWD/tmp/lambda-<tag>.zip"`.
   Check: it exits 0; note the `source_code_hash` it prints.
   If it fails: stop. Nothing has changed.

2. Snapshot the table:
   `bin/data-snapshot greeter-http-stage-GreetingsTable-OIWBVGR90REH "$PWD/tmp/stage-before.json"`.
   Check: it prints a counter item count and up to 20 sampled guests.
   If it fails: stop. Nothing has changed.

3. In a second terminal, start the watch:
   `bin/availability-watch https://lt3r6l2x4k.execute-api.eu-west-2.amazonaws.com 3600 "$PWD/tmp/stage-watch.txt"`.
   Check: `tmp/stage-watch.txt` gets a line every 5 seconds ending in `400 <version>`.
   If it fails: stop the watch with Ctrl-C and find out why stage is not
   answering before going on.

4. Delete the stack, keeping every resource:
   `aws cloudformation delete-stack --stack-name greeter-http-stage`, then
   `aws cloudformation wait stack-delete-complete --stack-name greeter-http-stage`.
   Check: the wait returns, `aws cloudformation describe-stacks --stack-name greeter-http-stage`
   says the stack does not exist, the watch still records `400 <version>`, and the
   function, table, key and API still exist (`aws lambda get-function --function-name greeter-http-stage-GreeterFunction-rGRRmhqF9xNr`,
   `aws dynamodb describe-table --table-name greeter-http-stage-GreetingsTable-OIWBVGR90REH`).
   If it fails: if the stack is `DELETE_FAILED`, do not retry with resources to
   skip; find the resource it names. The resources keep serving with no owner.
   Recover by fixing and continuing to step 5, or by importing them back into a
   CloudFormation stack with a resource import of `infra/template.yaml`.

5. Plan and gate:
   `TF init -reconfigure -backend-config=backend/stage.hcl`, then
   `TF plan -var-file=stage.tfvars -var "lambda_zip=$PWD/tmp/lambda-<tag>.zip" -out="$PWD/tmp/stage.tfplan"`,
   then `TF show -json "$PWD/tmp/stage.tfplan" > "$PWD/tmp/plan-stage.json"`,
   then `bin/tf-plan-check "$PWD/tmp/plan-stage.json"`.
   Check: the gate exits 0 with `import 33, add 0` and `destroy 0`, and its
   `lambda source_code_hash` equals the hash from step 1.
   If it fails: do not apply. The resources keep serving with no owner; fix the
   root and plan again, or re-adopt them into CloudFormation as in step 4.

6. Check the package again, right before apply, so the zip applied is the zip
   the gate saw: `openssl dgst -sha256 -binary "$PWD/tmp/lambda-<tag>.zip" | base64`.
   Check: it equals the `source_code_hash` from step 5.
   If it fails: the zip changed after the plan. Rebuild it (step 1) and plan
   again (step 5).

7. Apply the gated plan: `TF apply "$PWD/tmp/stage.tfplan"`. Then plan again with
   the same `-var-file`, the same `lambda_zip` and `-out="$PWD/tmp/stage.tfplan"`.
   Check: the apply reports 33 imported, 0 added, 0 destroyed, and the second plan
   shows no changes. The watch still records `400 <version>`.
   If it fails: if the apply stopped partway, run the same plan and gate again
   (step 5); imported resources stay in state. Never use `terraform import` or
   `terraform state` commands to force it.

8. Snapshot and compare:
   `bin/data-snapshot greeter-http-stage-GreetingsTable-OIWBVGR90REH "$PWD/tmp/stage-after.json"`, then
   `bin/data-compare "$PWD/tmp/stage-before.json" "$PWD/tmp/stage-after.json"`.
   Stop the watch with Ctrl-C and read its summary line.
   Check: `data-compare` exits 0, and the watch summary shows 0 failed or only
   failures you can explain.
   If it fails: read each line. A dropped counter item count is data loss: stop and
   investigate before prod. A guest whose count went up may have been greeted for
   real during the window: look for that guest's request in the function logs
   before treating it as loss. A guest "missing from the after sample" can be a new
   guest whose key hashes lower and pushed it out of the sample: check that guest's
   counter item directly before treating it as loss.

9. Remove the plan files: `rm -f "$PWD/tmp/stage.tfplan" "$PWD/tmp/plan-stage.json"`.
   Check: neither file exists.
   If it fails: delete them by hand; they hold the function's environment variables.

## Prod cutover

Start only when every stage check passed. The steps are the stage steps with
prod's names. The watch in step 3 is the one tool allowed to probe prod, for at
most 3600 seconds.

1. Build the prod package: `bin/package-lambda <tag> "$PWD/tmp/lambda-<tag>.zip"`.
   Check: it exits 0; note the `source_code_hash` it prints.
   If it fails: stop. Nothing in prod has changed.

2. Snapshot the table:
   `bin/data-snapshot greeter-http-prod-GreetingsTable-1UG4GQFCBKEED "$PWD/tmp/prod-before.json"`.
   Check: it prints a counter item count and up to 20 sampled guests.
   If it fails: stop. Nothing in prod has changed.

3. In a second terminal, start the watch:
   `bin/availability-watch https://dhsuw1brrc.execute-api.eu-west-2.amazonaws.com 3600 "$PWD/tmp/prod-watch.txt"`.
   Check: `tmp/prod-watch.txt` gets a line every 5 seconds ending in `400 <version>`.
   If it fails: stop the watch and find out why prod is not answering before going on.

4. Delete the stack, keeping every resource:
   `aws cloudformation delete-stack --stack-name greeter-http-prod`, then
   `aws cloudformation wait stack-delete-complete --stack-name greeter-http-prod`.
   Check: the stack does not exist, the watch still records `400 <version>`, and
   the function and table still exist (`aws lambda get-function --function-name greeter-http-prod-GreeterFunction-Uplk6xGT3iiH`,
   `aws dynamodb describe-table --table-name greeter-http-prod-GreetingsTable-1UG4GQFCBKEED`).
   If it fails: as in stage step 4. The resources keep serving with no owner.

5. Plan and gate:
   `TF init -reconfigure -backend-config=backend/prod.hcl`, then
   `TF plan -var-file=prod.tfvars -var "lambda_zip=$PWD/tmp/lambda-<tag>.zip" -out="$PWD/tmp/prod.tfplan"`,
   then `TF show -json "$PWD/tmp/prod.tfplan" > "$PWD/tmp/plan-prod.json"`,
   then `bin/tf-plan-check "$PWD/tmp/plan-prod.json"`.
   Check: the gate exits 0 with `import 33, add 0` and `destroy 0`, and its
   `lambda source_code_hash` equals the hash from step 1.
   If it fails: do not apply; fix the root and plan again, or re-adopt into
   CloudFormation as in stage step 4.

6. Check the package again: `openssl dgst -sha256 -binary "$PWD/tmp/lambda-<tag>.zip" | base64`.
   Check: it equals the `source_code_hash` from step 5.
   If it fails: rebuild the zip (step 1) and plan again (step 5).

7. Apply the gated plan: `TF apply "$PWD/tmp/prod.tfplan"`, then plan again with
   `-out="$PWD/tmp/prod.tfplan"`.
   Check: 33 imported, 0 added, 0 destroyed, and the second plan shows no changes.
   If it fails: as in stage step 7.

8. Snapshot and compare:
   `bin/data-snapshot greeter-http-prod-GreetingsTable-1UG4GQFCBKEED "$PWD/tmp/prod-after.json"`, then
   `bin/data-compare "$PWD/tmp/prod-before.json" "$PWD/tmp/prod-after.json"`.
   Stop the watch with Ctrl-C and read its summary line.
   Check: `data-compare` exits 0, and the watch shows 0 failed or only failures you
   can explain.
   If it fails: as in stage step 8. In prod, real guests greet during the window,
   so a count that went up is more likely a real greeting: confirm it in the
   function logs.

9. Remove the plan files: `rm -f "$PWD/tmp/prod.tfplan" "$PWD/tmp/plan-prod.json"`.
   Check: neither file exists.
   If it fails: delete them by hand.

## Adopt the shared roles

Moves the GitHub OIDC roles into the Terraform root `infra/terraform/shared`
(change `adopt-shared-roles`): `greeter-http-cd-deploy` becomes the prod CD
role, trusted only for the `prod` environment; `greeter-http-cd-stage` is
created for the `stage` environment; `greeter-http-slo-report` is adopted
unchanged. Run Terraform only as `terraform -chdir=infra/terraform/shared ...`,
written `TFS` below. The files are `tmp/shared.tfplan` and
`tmp/plan-shared.json`. Before `deploy-with-terraform` merges, CD stays disabled:
after the apply, no CD role can run `sam deploy`, and `greeter-http-cd-deploy`
no longer accepts a stage token.

1. Check that only `main` can use the CD roles. CD starts only on a
   `repository_dispatch`, which GitHub runs on the default branch, so every CD
   job's ref is `refs/heads/main` and the release commit is reached only by its
   SHA. The environments need no `v*` tag policy. For each of `stage` and
   `prod`, run
   `gh api repos/greeterhq/greeter-http/environments/<env> --jq .deployment_branch_policy`
   and
   `gh api repos/greeterhq/greeter-http/environments/<env>/deployment-branch-policies --jq '[.branch_policies[] | {name, type}]'`.
   These calls reach GitHub, not AWS.
   Check: `custom_branch_policies` is `true`, and the only policy is
   `{"name":"main","type":"branch"}` for both environments.
   If it fails: stop. Fix the environment's deployment branch policy in the
   repository settings first; nothing in AWS has changed.

2. Rehearse the plan:
   `TFS init -reconfigure -backend-config=backend/shared.hcl`, then
   `TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"`, then
   `TFS show -json "$PWD/tmp/shared.tfplan" > "$PWD/tmp/plan-shared.json"`.
   Check: the plan succeeds, so every policy-file validation (T4, T5, path)
   passed.
   If it fails: do not apply. A validation error names the policy file and the
   rule; fix the file in a branch and plan again.

3. Gate the plan: `bin/tf-plan-check --shared "$PWD/tmp/plan-shared.json"`.
   Check: it exits 0 and prints `plan-check: import 4, add 2, change 2, destroy 0`.
   If it fails: do not apply. Each line names a resource and the action or
   attributes the gate refuses; fix the root and plan again.

4. Review the plan: `TFS show "$PWD/tmp/shared.tfplan"`.
   Check: the prod role's `assume_role_policy` keeps only the `environment:prod`
   subject, its inline policy becomes `policies/cd-deploy-prod.json`, the stage
   role trusts only `environment:stage` with `policies/cd-deploy-stage.json`, and
   the SLO role and its policy show no change.
   If it fails: do not apply. Remove the plan files (step 7) and fix the root.

5. Apply from main. After the change has merged, check out `main`, plan again
   with `-out="$PWD/tmp/shared.tfplan"`, write `tmp/plan-shared.json` as in
   step 2, gate it as in step 3, then `TFS apply "$PWD/tmp/shared.tfplan"`.
   Check: 4 imported, 2 added, 2 changed, 0 destroyed, and a second
   `TFS plan -var-file=shared.tfvars` shows no changes.
   If it fails: run the plan again and read the error. To roll back, put back the
   old policy and trust from git history or `infra/terraform/inventory/shared.json`
   with `aws iam put-role-policy` and `aws iam update-assume-role-policy`, delete
   `greeter-http-cd-stage`, and remove the shared state.

6. Check both CD policies with the policy simulator. Neither CD role can be
   assumed from a workstation, so this replaces a plan made as the role. For
   each role (`arn:aws:iam::757721680185:role/greeter-http-cd-deploy` with
   `greeter-http-prod.json`, and `arn:aws:iam::757721680185:role/greeter-http-cd-stage`
   with `greeter-http-stage.json`), run
   `aws iam simulate-principal-policy --policy-source-arn <role arn> --action-names <actions> --resource-arns <arns> --query 'EvaluationResults[].[EvalActionName,EvalResourceName,EvalDecision]' --output table`
   for every action of its policy on the ARNs in its inventory. Add
   `--context-entries ContextKeyName=kms:ViaService,ContextKeyValues=lambda.eu-west-2.amazonaws.com,ContextKeyType=string`
   for the KMS actions, also `ContextKeyName=kms:GrantIsForAWSResource,ContextKeyValues=true,ContextKeyType=boolean`
   for `kms:CreateGrant`, and
   `ContextKeyName=iam:PassedToService,ContextKeyValues=lambda.amazonaws.com,ContextKeyType=string`
   for `iam:PassRole`. Then run it for a sample that must be denied:
   `lambda:DeleteFunction` and `dynamodb:DeleteTable` on its own ARNs,
   `lambda:UpdateFunctionCode` on the other environment's function, and
   `s3:GetObject` on `arn:aws:s3:::greeterhq-tfstate-757721680185-eu-west-2/greeter-http/shared.tfstate`
   and on the other environment's state object. It is read-only.
   The simulator is not evidence for `cloudwatch:DescribeAlarms`: it reported
   `allowed` on the composite alarms' ARNs while the first Terraform CD run was
   denied on `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`. For that
   action, and for any denial the simulator does not reproduce, CloudTrail is
   the evidence: the denied event names the resource the call was evaluated on.
   Check: every allowed case shows `allowed` and every sample case shows
   `implicitDeny`.
   If it fails: an unexpected `implicitDeny` on a read means the policy misses
   that action: add it to the policy file in a branch and go through steps 2 to 5
   again. An unexpected `allowed` means the policy is too wide: roll back as in
   step 5 and fix the file.

7. Remove the plan files: `rm -f "$PWD/tmp/shared.tfplan" "$PWD/tmp/plan-shared.json"`.
   Check: neither file exists.
   If it fails: delete them by hand.

## Apply a change to the CD policies

Applies a change to `policies/cd-deploy-stage.json` or `cd-deploy-prod.json`.
The current example is change `canary-role-policy-permission`, which gives each
CD role the statement `PutCanaryRolePolicy`: `iam:PutRolePolicy` on its own
environment's canary role only. The move of `greeter-http` to
greeter-infra-modules v0.2.0 needed it, because that move updates the canary
role's inline policy in place. An earlier example is change `tag-permissions`, which gave each
CD role the statements `TagOwnResources`, `TagApiPatch` and `TagApi`, so that
it can write the tags `Service` and `Environment` on its own environment's
resources. A Terraform change that writes those resource tags needs that apply
first. Another earlier example is change `read-composite-alarms`, which gave each CD role
`cloudwatch:DescribeAlarms` on `alarm:*` so CD could refresh the composite
alarms. You apply the shared root yourself, from `main`; CD never does, and
merging the pull request starts no apply run, because no path that triggers
`apply.yml` changes. There is no tool gate for this plan:
`bin/tf-plan-check --shared` accepts only the adoption plan, so you review the
plan by eye. `TFS` is as in "Adopt the shared roles", and every file is under
`tmp/`.

A Terraform change that needs a new CD permission must not merge before the
policy apply has succeeded (step 3), because its own apply would fail with
`AccessDenied`. For example, the move of `greeter-http` to
greeter-infra-modules v0.2.0 merged only after the apply in step 3 had
succeeded.

1. Plan from main: after the change has merged, check out `main`, then
   `TFS init -reconfigure -backend-config=backend/shared.hcl` and
   `TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"`.
   Check: the plan succeeds (every policy-file validation passed) and shows
   `0 to add, 2 to change, 0 to destroy`.
   If it fails: do not apply. A validation error names the policy file and the
   rule; fix the file in a branch, merge, and plan again.

2. Review the plan by eye: `TFS show "$PWD/tmp/shared.tfplan"`.
   Check: the only changes are the `policy` of
   `module.cd_stage_role.aws_iam_role_policy.this` and of
   `module.cd_prod_role.aws_iam_role_policy.this`, and each diff only adds what
   the change added. For `canary-role-policy-permission` each diff only adds the
   statement `PutCanaryRolePolicy`, with `iam:PutRolePolicy` on that
   environment's canary role (`canary.ExecutionRoleArn` in its inventory) and no
   `Condition`. No statement is removed or changed, and the new statement has no
   function role, no `*` and no other IAM write. (For `tag-permissions` each diff
   instead only added the three statements `TagOwnResources`, `TagApiPatch` and
   `TagApi`, with no statement removed or changed, and no resource of the other
   environment, no `*` and no untag action in them. For
   `read-composite-alarms` the diff instead removed
   `cloudwatch:DescribeAlarms` from `CloudWatchAlarms` and added the statement
   `CloudWatchDescribeAlarms` with `cloudwatch:DescribeAlarms` on
   `arn:aws:cloudwatch:eu-west-2:757721680185:alarm:*`.) No role, trust policy or
   SLO resource changes.
   If it fails: do not apply. Remove the plan file (step 5) and find out why
   the plan differs from the merged policy files.

3. Apply the reviewed plan: `TFS apply "$PWD/tmp/shared.tfplan"`, then
   `TFS plan -var-file=shared.tfvars` again.
   Check: the apply reports 0 added, 2 changed, 0 destroyed, and the second
   plan shows no changes. After this step succeeds, a Terraform change that needs
   the new permission may merge.
   If it fails: read the error; nothing else has changed, and a Terraform change
   that needs the new permission must stay unmerged. To roll back, revert the change on `main` and go through
   steps 1 to 3 again.

4. Only for `read-composite-alarms`; for any other change, including
   `tag-permissions` and `canary-role-policy-permission`, skip this step and go to step 5. Re-run the failed jobs of
   the v0.5.33 CD run:
   `gh run rerun 50374859632 --failed --repo greeterhq/greeter-http`.
   Check: in the re-run, "Terraform plan (stage)" of `deploy-stage` refreshes
   both composite alarms (`fast_burn_page` and `slow_burn_ticket`) and the plan
   gate passes. When you skip the step, there is nothing to check.
   If it fails: nothing was applied. If the plan fails with another
   `AccessDenied`, find the denied event in CloudTrail and fix the policy as
   `policies/README.md` says ("If a deploy fails with AccessDenied"), then go
   through steps 1 to 4 again.

5. Remove the plan file: `rm -f "$PWD/tmp/shared.tfplan"`.
   Check: the file does not exist.
   If it fails: delete it by hand.

## Turn on drift detection

Creates the read-only drift role, turns deletion protection on for both
tables, and starts the nightly `.github/workflows/drift.yml` (change
`detect-drift`). The workflow plans stage and prod with `-lock=false
-detailed-exitcode`, fails on any change, and fails unless each table has
deletion protection on. `TFS` is as in "Adopt the shared roles", and every
file is under `tmp/`. Deletion protection is turned on with the AWS CLI, never
with a local `terraform apply`: a local apply writes the local zip path to the
function's `filename`, which the drift plan would then report.

1. Merge the `detect-drift` pull request into `main`.
   Check: the CI run on the merge commit of `main` is green.
   If it fails: do not go on. Fix forward on a branch; nothing in AWS has
   changed.

2. Plan the shared root from `main` and gate it: check out `main`, then
   `TFS init -reconfigure -backend-config=backend/shared.hcl`,
   `TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"`,
   `TFS show -json "$PWD/tmp/shared.tfplan" > "$PWD/tmp/plan-shared.json"`, and
   `bin/tf-plan-check --shared "$PWD/tmp/plan-shared.json"`.
   Check: the gate exits 0 and prints `plan-check: import 0, add 2, change 0, destroy 0`;
   the two creates are `module.drift_role.aws_iam_role.this` and
   `module.drift_role.aws_iam_role_policy.this`.
   If it fails: do not apply. Each stderr line names a resource and its action
   or attributes; a change to another role means main and the live roles
   differ, which must be fixed first. Remove the plan files (step 3).

3. Apply the gated plan: `TFS apply "$PWD/tmp/shared.tfplan"`, then
   `rm -f "$PWD/tmp/shared.tfplan" "$PWD/tmp/plan-shared.json"`.
   Check: the apply reports 0 imported, 2 added, 0 changed, 0 destroyed, a
   second `TFS plan -var-file=shared.tfvars` shows no changes, and neither plan
   file exists.
   If it fails: run the plan and the gate again (step 2) and read the error.
   To undo, revert the change on `main` and apply the shared root again, which
   deletes the drift role.

4. Turn deletion protection on for both tables, with your admin profile:
   `aws dynamodb update-table --table-name greeter-http-stage-GreetingsTable-OIWBVGR90REH --deletion-protection-enabled`
   and
   `aws dynamodb update-table --table-name greeter-http-prod-GreetingsTable-1UG4GQFCBKEED --deletion-protection-enabled`.
   Check: for each table,
   `aws dynamodb describe-table --table-name <table> --query Table.DeletionProtectionEnabled --output text`
   prints `True`.
   If it fails: run the `update-table` command again for that table and read
   the error. Never set protection to false, and never use a local
   `terraform apply` for this.

5. Start this step only after step 4's check prints `True` for both tables.
   Cut release v0.5.34, as "Deploy and roll back with Terraform" step 5 does:
   bump `lib/greeter_http/version.rb` and `info.version` in `openapi.yaml`
   to 0.5.34 on `main` through a pull request, then `git tag v0.5.34 origin/main`
   and `git push origin v0.5.34`. It ships `table_deletion_protection = true`,
   which the live tables already have.
   Check: the "Plan gate" summary of `deploy-stage` and of `deploy-prod` shows
   `plan-check: import 0, add 0, change 1, destroy 0`, with only
   `module.api.aws_lambda_function.this` listed.
   If it fails: if a Plan gate lists the table, that environment's table is
   still unprotected. Release mode lets that change through, but the CD role
   has no `dynamodb:UpdateTable`, so the apply fails with AccessDenied,
   possibly after the Lambda was updated. Run step 4 for that table, check that
   it prints `True`, then re-run the failed jobs with
   `gh run rerun <run-id> --failed --repo greeterhq/greeter-http`. For any
   other failure, follow "Deploy and roll back with Terraform".

6. Set the drift role for the workflow:
   `gh variable set AWS_DRIFT_ROLE_ARN --repo greeterhq/greeter-http --body "$(TFS output -raw drift_role_arn)"`.
   Check: `gh variable list --repo greeterhq/greeter-http` shows
   `AWS_DRIFT_ROLE_ARN` with the `greeter-http-drift` ARN.
   If it fails: set it again; until it is set, every drift run fails at its
   first check with a fixed message.

7. Run the workflow by hand:
   `gh workflow run drift.yml --repo greeterhq/greeter-http --ref main`.
   Check: both jobs, `Drift (stage)` and `Drift (prod)`, pass; each job summary
   says no drift, and the protection check reports `True` ("Deletion protection
   is on").
   If it fails: read the job summary and follow "When drift is reported"
   below.

### When drift is reported

A failing run names the cause in its job summary or its `::error::` line.

- **Drift.** The summary lists, in a fenced block, the address of each
  resource the plan would change and the plan's `Plan:` line. No value is
  shown. Find out who changed the resource (CloudTrail for the address's
  resource) and decide which value is right. If the reviewed configuration on
  `main` is right, a release puts it back: the next CD deploy applies the
  configuration. If the live value is the one to keep, change the
  configuration on `main` first, then release. Never apply the service root
  locally to fix drift.
- **After "Roll back prod".** That roll-back keeps its local apply, which
  writes the local zip path to the function's `filename` in state. The next
  drift run of prod then reports `module.api.aws_lambda_function.this` with
  only `filename` changed. That is expected and clears at the next CD deploy.
  Any other changed attribute is real drift.
- **A local plan of the service root.** It shows a change of the function's
  `filename`, because the stored path is the one on the GitHub runner. Only that
  change is expected. Any other changed attribute is real, and nothing is
  applied locally to clear it.
- **A policy check failed.** The step
  `Check the drift plan against the policies` shows `policy: <rule-id>: <address>`
  lines, or `policy: error`, in the job summary. The policies come from `main`,
  while the configuration comes from the applied release, so a stricter policy
  on `main` can fail the nightly run before the next release. This is intended.
  Read the job summary, look up the fix of the rule id in the section "Policy on
  pull request", fix the configuration through a pull request and the normal
  apply or release, and never apply locally. For `policy: error`, run
  `drift.yml` again by hand once, and tell the maintainer of this repository
  when it repeats: the check could not run, or it left no valid result.
- **Deletion protection off.** Run the same
  `aws dynamodb update-table --table-name <table> --deletion-protection-enabled`
  command for that environment's table, then run `drift.yml` by hand
  (step 7). Never fix it by setting the value to `false`, and never by a local
  `terraform apply`.
- **The plan failed.** The log shows only the plan's `Error:` lines. An
  `AccessDenied` means the drift policy misses a read: fix it as
  `infra/terraform/shared/policies/README.md` says ("If a deploy fails with
  AccessDenied"), in `drift.json`.

## Deploy and roll back with Terraform

Turns CD back on once it deploys with Terraform (change
`deploy-with-terraform`). From then on, CD packages the release's zip with
`bin/package-lambda`, plans the release commit's root with `release_tag` and
`root_ref`, gates the plan with `bin/tf-plan-check --release`, and applies the
saved plan, first in stage and then, after approval, in prod. Start only when
"Adopt the shared roles" is done and `cd.yml` is still disabled. `TFS` is as in
"Adopt the shared roles", and `TF` as in "Rules for every step".

1. Merge the `deploy-with-terraform` pull request into `main`.
   Check: the CI run on the merge commit of `main` is green, and
   `gh workflow list --repo greeterhq/greeter-http --all` still shows `cd.yml`
   as disabled_manually.
   If it fails: do not go on. Fix forward on a branch; CD stays disabled and
   nothing in AWS has changed.

2. Point each environment at its own CD role, then delete the repository-level
   variable, which holds the prod role today:
   `TFS init -reconfigure -backend-config=backend/shared.hcl`, then
   `gh variable set AWS_DEPLOY_ROLE_ARN --env stage --repo greeterhq/greeter-http --body "$(TFS output -raw cd_stage_role_arn)"`,
   `gh variable set AWS_DEPLOY_ROLE_ARN --env prod --repo greeterhq/greeter-http --body "$(TFS output -raw cd_prod_role_arn)"`,
   and `gh variable delete AWS_DEPLOY_ROLE_ARN --repo greeterhq/greeter-http`.
   Check: `gh variable list --env stage --repo greeterhq/greeter-http` shows
   the `greeter-http-cd-stage` ARN, `gh variable list --env prod --repo greeterhq/greeter-http`
   shows the `greeter-http-cd-deploy` ARN, and `gh variable list --repo greeterhq/greeter-http`
   no longer lists `AWS_DEPLOY_ROLE_ARN`.
   If it fails: do not enable CD. Set the missing variable again; a job whose
   environment lacks it fails at the credentials step, and each role refuses the
   other environment's token.

3. Turn on release immutability for `greeterhq/greeter-http`: in the
   repository settings, under General, Releases, enable release immutability.
   CI publishes a release only after all four assets are attached, so every
   release from now on is locked as published.
   Check: the setting shows as on in the repository settings.
   If it fails: do not enable CD. Without immutability a release's zip and its
   `.sha256` can be replaced together after CI publishes them.

4. Enable CD: `gh workflow enable cd.yml --repo greeterhq/greeter-http`.
   Check: `gh workflow list --repo greeterhq/greeter-http --all` shows `cd.yml`
   as active.
   If it fails: run the command again; push no tag while `cd.yml` is disabled.

5. Release: bump `lib/greeter_http/version.rb` on `main` through a pull
   request, then tag the merge commit and push the tag:
   `git tag v<major>.<minor>.<patch> origin/main` and
   `git push origin v<major>.<minor>.<patch>`.
   Check: the CI `release` job publishes the release with exactly
   `greeter-http-<tag>.zip`, its `.sha256`, `openapi.yaml` and
   `openapi.yaml.sha256`
   (`gh release view <tag> --repo greeterhq/greeter-http --json assets --jq '.assets[].name'`),
   and the CD run's `deploy-stage` job summary lists only the function's update
   under "Plan gate (stage)".
   If it fails: if CI fails, nothing is published or deployed; fix forward with
   a new patch tag. If `deploy-stage` fails at the gate, nothing was applied;
   see the note below. If stage fails the acceptance gate, k6 or ZAP,
   `restore-stage` puts the last good release back. If the prod smoke fails, roll
   prod back as below.

### Roll back prod

CD does not roll prod back. If the prod smoke fails, or a release misbehaves
in prod, apply the last good release's zip with the root at the failed
release's commit, as `restore-stage` does for stage. `<good>` is the last tag
that passed in prod and `<failed>` the tag to roll back. `TFR` below is
`terraform -chdir=tmp/rollback-root/infra/terraform/greeter-http`.

1. Check out the failed release's root:
   `git worktree add --detach "$PWD/tmp/rollback-root" <failed>`.
   Check: `git -C tmp/rollback-root rev-parse HEAD` is the commit of `<failed>`.
   If it fails: stop. Nothing has changed.

2. Package the last good release:
   `bin/package-lambda <good> "$PWD/tmp/lambda-<good>.zip"`.
   Check: it exits 0; note the `source_code_hash` it prints.
   If it fails: stop. Nothing has changed.

3. Plan and gate:
   `TFR init -reconfigure -backend-config=backend/prod.hcl -lockfile=readonly`, then
   `TFR plan -var-file=prod.tfvars -var "lambda_zip=$PWD/tmp/lambda-<good>.zip" -var "release_tag=<good>" -var "root_ref=$(git -C tmp/rollback-root rev-parse HEAD)" -out="$PWD/tmp/prod.tfplan"`,
   then `TFR show -json "$PWD/tmp/prod.tfplan" > "$PWD/tmp/plan-prod.json"`,
   then `bin/tf-plan-check --release "$PWD/tmp/plan-prod.json"`.
   Check: the gate exits 0, lists only the function's update, and its
   `lambda source_code_hash` equals the hash from step 2.
   If it fails: do not apply. Read each line the gate prints; a roll-back must
   change only the function's code. A line that ends
   `settings change only through apply on merge (runbook)` means the root at
   `<failed>` lacks a function setting that was merged and applied after that
   release, and the plan would revert it. Lines that end
   `apply from main first (runbook)` have the same cause when the root at
   `<failed>` lacks another infrastructure change that was merged and applied
   after that release (for example the resource tags of `default-tags`, once they
   are applied), and the same way out. Do steps 1 to 3 again with the root at
   the newest `main` commit whose `apply.yml` run applied to prod, in place of
   `<failed>`. Find that commit and check its prod job:
   `gh run list --repo greeterhq/greeter-http --workflow apply.yml --branch main --status success --limit 1 --json databaseId,headSha --jq '.[] | "\(.databaseId) \(.headSha)"'`
   prints the run id and the commit (`<applied>`), and
   `gh run view <run id> --repo greeterhq/greeter-http --json jobs --jq '.jobs[] | select(.name == "Apply (prod)") | .conclusion'`
   must print `success`. Then replace the root:
   `git worktree remove "$PWD/tmp/rollback-root"`,
   `git fetch origin main` and
   `git worktree add --detach "$PWD/tmp/rollback-root" <applied>`, and run the
   whole of this step again: `init` first, because the new worktree has no
   `.terraform`, then the plan and the gate. `root_ref` is then `<applied>`. Stage
   uses the same way out when `restore-stage` is refused, with `stage` for
   `prod` in the commands, in the backend and variable files and in the job name
   `Apply (stage)`.

4. Apply the gated plan: `TFR apply "$PWD/tmp/prod.tfplan"`, then
   `bin/smoke` with `GREETER_BASE_URL` set to `$(TFR output -raw api_endpoint)`.
   Check: the apply changes 1 resource, and `bin/smoke` passes.
   If it fails: run steps 3 and 4 again. Never use `terraform import` or
   `terraform state` commands to force it.

5. Clean up:
   `rm -f "$PWD/tmp/prod.tfplan" "$PWD/tmp/plan-prod.json"` and
   `git worktree remove "$PWD/tmp/rollback-root"`.
   Check: neither plan file exists, and `git worktree list` no longer shows
   `tmp/rollback-root`.
   If it fails: delete them by hand; the plan files hold the function's
   environment variables.

### A release that needs another change

Release mode passes only an update of the function's code and turning the table's
deletion protection on. A release that needs any other change (an alarm, SNS,
logs, the API, the canary, KMS or IAM) fails the gate in `deploy-stage`, with
`apply from main first (runbook)` on each line, and nothing is applied. Ship it
in two steps: merge the change, plan it from `main` with `TF` for each
environment, gate it (`bin/tf-plan-check` in adoption mode where it applies,
otherwise by eye), and apply it. Only then tag the release, whose CD plan then
holds only the function's code update.

### Fixing a bad release

With release immutability on, the tag of a published release cannot be reused
or moved, and its assets cannot be replaced. A bad release is fixed forward
with a new patch tag: fix `main`, bump the patch version, and tag again.

## After both cutovers

Leave `cd.yml` disabled. Enable it again only with "Deploy and roll back with
Terraform" step 4, after `deploy-with-terraform` has merged and the shared roles
are applied. Keep the snapshot and watch files under `tmp/` as evidence until
then.

## Remove SAM

Finishes change `remove-sam`: the SAM template, the roll-back script, the local
env file, cfn-lint and the setup-sam pin exception are gone from the repo, and
nothing deploys with SAM. Start only when "Deploy and roll back with Terraform"
is done and CD deploys with Terraform. `PROD_STACK_NAME` stays: the SLO report
uses it as the `Stack` dimension.

1. Merge the `remove-sam` pull request into `main`, with its archive commit.
   Check: the CI run on the merge commit of `main` is green, including the
   Security Test and Terraform jobs.
   If it fails: do not go on. Fix forward on a branch; nothing in AWS or in the
   repository settings has changed.

2. Delete the repository variable that no workflow reads any more:
   `gh variable delete STAGE_STACK_NAME --repo greeterhq/greeter-http`.
   Check: `gh variable list --repo greeterhq/greeter-http` no longer lists
   `STAGE_STACK_NAME` and still lists `PROD_STACK_NAME`.
   If it fails: run the command again. A leftover variable is harmless, because
   no workflow reads it; never delete `PROD_STACK_NAME`.

3. Release v0.5.35 as "Deploy and roll back with Terraform" step 5: bump
   `lib/greeter_http/version.rb` and `openapi.yaml` to `0.5.35` on `main`
   through a pull request, then tag the merge commit `v0.5.35` and push the tag.
   Check: the CD run's "Plan gate (stage)" summary of `deploy-stage`, and after
   approval the "Plan gate (prod)" summary of `deploy-prod`, each show
   `import 0, add 0, change 1, destroy 0` with only the Lambda function listed.
   If it fails: if a gate shows any other change, nothing was applied; stop and
   compare the plan with `main` before releasing again. If stage fails the
   acceptance gate, k6 or ZAP, `restore-stage` puts the last good release back;
   if the prod smoke fails, roll prod back as in "Roll back prod".

4. Check the version header of both APIs with one malformed request each, which
   writes nothing and is marked synthetic:
   `curl -s -o /dev/null -D - -X POST -H 'Content-Type: application/json' -H 'X-Greeter-Synthetic: true' --data '{' https://lt3r6l2x4k.execute-api.eu-west-2.amazonaws.com/greetings`
   for stage, and the same with `https://dhsuw1brrc.execute-api.eu-west-2.amazonaws.com/greetings`
   for prod.
   Check: each prints `x-greeter-version: 0.5.35` (and status `400`).
   If it fails: if a header shows the old version, look at that environment's
   CD job; send no other traffic to prod. Roll prod back as in "Roll back prod"
   if its smoke failed.

## Plan on pull request

Turns on `.github/workflows/plan.yml` (change `plan-on-pull-request`): every
pull request from this repository gets a read-only Terraform plan of stage and
prod, one comment with a section per environment, and two status checks,
"Terraform plan (stage)" and "Terraform plan (prod)". Start only after the
change has merged into `main`. `TFS` is as in "Adopt the shared roles", and
every file is under `tmp/`.

The plan role trusts this repository's `pull_request` subject, so anyone with
write access to the repository can read both environments' service state
through it, for example with a branch that edits `plan.yml` (design.md S2).
Keep write access to the repository small, and keep secrets out of the
Terraform state.

A pull request that changes none of the relevant files (design.md D10: the
service root, `bin/tf-plan-check`, `bin/package-lambda`,
`.github/workflows/plan.yml` and `docs/slos.yaml`) still runs both plan
checks. They pass with a notice in the job summary and create no comment (an
existing plan comment is updated to say that no plan ran), so the required
checks never block such a pull request.

1. Plan the shared root from `main`, gate it and apply it: check out `main`,
   then `TFS init -reconfigure -backend-config=backend/shared.hcl`,
   `TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"`,
   `TFS show -json "$PWD/tmp/shared.tfplan" > "$PWD/tmp/plan-shared.json"`,
   `bin/tf-plan-check --shared "$PWD/tmp/plan-shared.json"`, and only when the
   gate passes, `TFS apply "$PWD/tmp/shared.tfplan"`. Then
   `rm -f "$PWD/tmp/shared.tfplan" "$PWD/tmp/plan-shared.json"`.
   Check: the gate exits 0 and prints `plan-check: import 0, add 2, change 0, destroy 0`,
   and the only creates are `module.plan_role.aws_iam_role.this` and
   `module.plan_role.aws_iam_role_policy.this`; the apply reports 0 imported,
   2 added, 0 changed, 0 destroyed; a second `TFS plan -var-file=shared.tfvars`
   shows no changes; neither plan file exists. Also read the
   `function_environment` values in `infra/terraform/greeter-http/stage.tfvars`
   and `prod.tfvars`: none of them is a secret, because the plan role can read
   the state that holds them.
   If it fails: do not apply. Each stderr line of the gate names a resource and
   its action or attributes; a change to another role means `main` and the
   live roles differ, which must be fixed first. If a `function_environment`
   value is a secret, stop and move it out of the configuration before going
   on. Remove the plan files with the `rm -f` command above. To undo an apply,
   revert the change on `main` and apply the shared root again, which deletes
   the plan role.

2. Set the plan role for the workflow:
   `gh variable set AWS_PLAN_ROLE_ARN --repo greeterhq/greeter-http --body "$(TFS output -raw plan_role_arn)"`.
   Check: `gh variable list --repo greeterhq/greeter-http` shows
   `AWS_PLAN_ROLE_ARN` with the `greeter-http-plan` ARN.
   If it fails: set it again. Until it is set, every plan job that plans fails
   at its plan role check with a fixed message.

3. Create the approval label:
   `gh label create allow-stateful-destroy --repo greeterhq/greeter-http --description "Approve deleting or replacing a stateful resource in a Terraform plan" --color D93F0B`.
   Check: `gh label list --repo greeterhq/greeter-http --search allow-stateful-destroy`
   shows the label with that description.
   If it fails: if the label already exists, check its name and description
   with `gh label edit`; otherwise run the command again.

4. Open a test pull request from a branch of this repository that changes only
   a comment line in `infra/terraform/greeter-http/main.tf`.
   Check: both plan checks, "Terraform plan (stage)" and "Terraform plan
   (prod)", pass; the pull request has one comment with a section per
   environment, each showing `plan-check: import 0, add 0, change 0, destroy 0`
   and a `plan-digest:` line; the Lambda function
   (`module.api.aws_lambda_function.this`) is not listed; each plan check's job
   summary shows that the relevance check ran without its
   "the change lookup failed" line. Push a second commit: the second push
   updates the same comment, and no second comment appears. Then have an admin add the label
   `allow-stateful-destroy`: the job summary of each re-run plan job reports
   "approval found". Remove the label and close the pull request without
   merging.
   If it fails: "Not authorized to perform sts:AssumeRoleWithWebIdentity"
   means the subject GitHub sends differs from `plan_subjects` in
   `infra/terraform/shared/shared.tfvars`; fix it there and apply as in step 1.
   A "lookup failed" line means the job token could not list the changed
   files; the plan still runs, so check the plan jobs' `pull-requests: read`
   permission. No "approval found" with the label added by an admin means the
   permission lookup failed; the summary line says which lookup, and the gate
   fails closed. An `AccessDenied` in the plan means the drift policy misses a
   read: fix `drift.json` as `infra/terraform/shared/policies/README.md` says.

5. Make the two plan checks required in the ruleset `main-protection`. Find
   the ruleset id with
   `gh api repos/greeterhq/greeter-http/rulesets --jq '.[] | select(.name == "main-protection") | .id'`,
   then read the ruleset with
   `gh api repos/greeterhq/greeter-http/rulesets/<id> > "$PWD/tmp/ruleset.json"`,
   write the new rule list, keeping every rule that is not
   `required_status_checks`, with
   `jq '{name, target, enforcement, conditions, bypass_actors, rules: ([.rules[] | select(.type != "required_status_checks")] + [{type: "required_status_checks", parameters: {strict_required_status_checks_policy: true, required_status_checks: [{context: "Linting"}, {context: "Terraform"}, {context: "Functional Test"}, {context: "OpenSpec"}, {context: "Terraform plan (stage)"}, {context: "Terraform plan (prod)"}]}}])}' "$PWD/tmp/ruleset.json" > "$PWD/tmp/ruleset-new.json"`,
   and write it back with
   `gh api --method PUT repos/greeterhq/greeter-http/rulesets/<id> --input "$PWD/tmp/ruleset-new.json"`.
   Then `rm -f "$PWD/tmp/ruleset.json" "$PWD/tmp/ruleset-new.json"`.
   Check: read the ruleset back with
   `gh api repos/greeterhq/greeter-http/rulesets/<id> --jq '.rules[] | select(.type == "required_status_checks") | .parameters | [.strict_required_status_checks_policy, ([.required_status_checks[].context] | sort)]'`:
   it prints strict `true` and exactly the six contexts `Functional Test`,
   `Linting`, `OpenSpec`, `Terraform`, `Terraform plan (prod)` and
   `Terraform plan (stage)`; every other rule of `tmp/ruleset.json` is still
   there; neither file exists any more.
   If it fails: a `PUT` replaces the whole rule list, so compare the rules read
   back with `tmp/ruleset.json` before removing it, and write the old file back
   with the same `gh api --method PUT` command if a rule is missing. Then
   remove both files with the `rm -f` command above.

## Cost on pull request

Turns on `.github/workflows/cost.yml` (change `cost-on-pull-request`): every
pull request gets one Infracost comment with a project for
`greeter-http-stage` and one for `greeter-http-prod`, listed in `infracost.yml`.
Infracost reads the Terraform code of the base and of the head, not a plan, so
the job has no AWS access.

`Infracost` is not a required status check, so a failed or skipped run never blocks a merge.

The job holds one secret, the Infracost CLI v2 token. A pull request from a fork
or from Dependabot gets an empty secret, so the job writes a notice and passes
without a comment.

Read this before step 1:

- A branch of this repository can change `.github/workflows/cost.yml` and read the token.
  The token is a revocable CLI v2 token, valid for the whole Infracost
  organization, and it is not an AWS credential. Step 3 revokes and replaces it.
- Infracost evaluates the head's Terraform in a container that holds the token
  and the job's `GITHUB_TOKEN` (`pull-requests: write`). A reviewer therefore
  reads any change under `.github/workflows/`, to `infracost.yml` and under
  `infra/terraform/` before approving it, not only the workflow files. The
  ruleset `main-protection` requires a pull request with 0 approvals and there is
  no CODEOWNERS, so this is a rule the owner applies, not a control.
- Read the Actions permissions of the repository with
  `gh api repos/greeterhq/greeter-http/actions/permissions/workflow`. Expect
  `can_approve_pull_request_reviews` false and `default_workflow_permissions`
  read, because the job's `GITHUB_TOKEN` can write to pull requests. If either
  differs, change it in the repository settings before step 1.

The pull request that adds `cost.yml` runs its own head's workflow, so it is the
first test of step 2. Set the secret (step 1) first, then re-run the check.

1. Create a CLI v2 token in Infracost Cloud: Organization settings, CLI tokens,
   Create CLI v2 tokens. Name it `greeter-http-ci` and copy the value once. Set
   it as a repository Actions secret, not a Dependabot secret:
   `gh secret set INFRACOST_CLI_AUTHENTICATION_TOKEN --repo greeterhq/greeter-http`
   `gh` asks for the value at a prompt. Paste it there. Do not pass the value
   on the command line, where the shell history would keep it.
   Check: `gh secret list --repo greeterhq/greeter-http` shows
   `INFRACOST_CLI_AUTHENTICATION_TOKEN` with an updated time (it never shows
   the value).
   If it fails: the token must be a CLI v2 token, not a v0.1 API key. Create
   it again under "Create CLI v2 tokens" and run the command again. A `gh`
   error about permissions means your login cannot write secrets of this
   repository.

2. Open a test pull request from a branch of this repository that changes only
   a comment line in `infra/terraform/greeter-http/main.tf`, and read the
   Infracost comment.
   Check: the `Infracost` check passes; one Infracost comment appears with a
   project `greeter-http-stage` and a project `greeter-http-prod`, each with a
   monthly cost; a second push updates the same comment. The plan checks run on
   this pull request too, and they are required; `Infracost` is not. Close the
   pull request without merging.
   If it fails: a job summary with the notice "The Infracost token is empty"
   means the secret is empty. That is expected for a fork or Dependabot pull
   request. On a pull request from a branch of this repository, set the secret
   as in step 1 and re-run the check. An error that names `release_tag`,
   `root_ref` or `lambda_zip` means Infracost needs values for the three
   variables that have no default: the fix is a `terraform: vars` entry per
   project in `infracost.yml`, in a follow-up change. An error about a module
   source means the module repository `greeter-infra-modules` is not public, or
   the container could not reach it; do not add credentials to the job, and
   raise it as a separate decision.

3. Revoke and rotate the token, after a suspected leak or on a schedule you
   choose. In Infracost Cloud, revoke `greeter-http-ci` on the CLI tokens page,
   create a new CLI v2 token with the same name, and set the secret again:
   `gh secret set INFRACOST_CLI_AUTHENTICATION_TOKEN --repo greeterhq/greeter-http`
   Paste the new value at the prompt. Then re-run the `Infracost` check on an
   open pull request.
   Check: the re-run passes and the Infracost comment updates; the old token no
   longer works, because it is revoked.
   If it fails: run the `gh secret set` command again and re-run the check. If
   the check still fails, confirm in Infracost Cloud that the new token is a
   CLI v2 token and that the old one is revoked, and look at the job summary:
   a notice that the token is empty means the secret did not reach the job.

## Policy on pull request

Turns on the ten plan policies of `policy/plan/` in the two plan checks of
`.github/workflows/plan.yml` (change `policy-on-pull-request`). After the
plan, each plan job checks the plan JSON of its environment with conftest and
fails the job when a policy denies a resource. Nothing here needs a setting or
a command from you: it runs on every pull request that plans.

How to read a denial. The report of a plan check ends with the line
`policy: pass`, or with a line `policy: <rule-id>: <address>` for each denial,
or with `policy: error` when conftest could not run or its result was
unusable. The
denial appears in the job summary of the plan check and as a `policy:` line in
the plan comment. A line holds no attribute value, only the rule and the
resource address. To see the value, read the Terraform configuration or a local
plan that the user runs; this runbook never asks you to print a plan value into
a log. For `policy: error`, re-run the check once, and if it repeats, tell the
maintainer of this repository, because the policy check could not run, or it
left no valid result.

Where the policies come from. The policies are read from the base commit of the
pull request, so a change to `policy/` is not used for the plan of the pull
request that makes it: it applies only after it merges. A pull request that
changes only `policy/` runs no plan, and `conftest verify` in the
`Terraform` job tests such a change.

How to fix each rule. The fix is in this repository unless the sentence says
that a module has no input for it. The module inputs below were read at tag
`v0.2.0` of `greeter-infra-modules`, after a check that no `variables.tf`
changed between `v0.1.0` and `v0.2.0`:
`git -C ../greeter-infra-modules diff v0.1.0 v0.2.0 -- modules` shows no
`variables.tf`. Make the same check before you rely on this list for a later
version.

- `dynamodb-deletion-protection`: set `table_deletion_protection` to `true` in
  the tfvars file of the environment, which feeds `deletion_protection_enabled`
  of the table.
- `dynamodb-point-in-time-recovery`: the module `dynamodb-counter` has no input
  for it and always turns point-in-time recovery on, so the fix is to restore
  that setting in `greeter-infra-modules`, not in this root.
- `dynamodb-sse-enabled`: the module `dynamodb-counter` has no input for it and
  always turns server-side encryption on, so the fix is to restore that setting
  in `greeter-infra-modules`, not in this root.
- `kms-key-rotation`: the module `kms-key` has no input for it and always sets
  `enable_key_rotation` to `true`, so the fix is to restore that setting in
  `greeter-infra-modules`, not in this root.
- `log-group-retention`: set `log_retention_days` to a positive number of days
  in the tfvars file of the environment, which feeds `retention_in_days` of the
  module `lambda-http-api`.
- `log-group-kms-key`: pass a KMS key ARN as `kms_key_arn` of the
  `lambda-http-api` module call in `infra/terraform/greeter-http/main.tf`, which
  that module gives to both of its log groups.
- `iam-wildcard-resource`: name the resource in the statement, or, when the
  action has no resource type, add the action to the allowlist in
  `policy/plan/iam.rego` in a policy pull request with the reason, and read the
  allowed actions there. `cloudwatch:PutMetricData` is not on the allowlist. It
  needs `Resource "*"`, so on `"*"` it passes only with a `Condition` of
  `StringEquals` on `cloudwatch:namespace` with a non-empty value.
- `iam-broad-resource`: name the service and the resource in the statement
  instead of a wildcard such as `arn:aws:s3:::*`, or, when the action takes no
  resource type, ask in a policy pull request for the allowlist in
  `policy/plan/iam.rego` to grow. `cloudwatch:PutMetricData` is not on the
  allowlist: it needs a `Condition` of `StringEquals` on `cloudwatch:namespace`
  with a non-empty value, also on a broad resource.
- `iam-not-action-or-resource`: replace `NotAction` or `NotResource` in the
  Allow statement with an explicit `Action` and `Resource`; the modules
  `lambda-http-api` and `observability` build their statements inside the module
  and have no input for them, so a statement of a module is changed in
  `greeter-infra-modules`.
- `iam-admin-managed-policy`: remove `AdministratorAccess`, `PowerUserAccess` or
  `IAMFullAccess` from `function_managed_policy_arns` in the tfvars file of the
  environment, which feeds `managed_policy_arns` of the module
  `lambda-http-api`, and attach a narrower policy.

Move to a later module version. Each root names the version once, in the line
`module_ref = "<commit>" # <tag>` of its own `locals` block: one line in
`infra/terraform/greeter-http/main.tf` and one in `infra/terraform/shared/main.tf`.
Take the commit with `git -C ../greeter-infra-modules rev-parse <tag>^{commit}`.
Before you change the lines, read
`git -C ../greeter-infra-modules diff <old tag> <new tag> -- modules` and check
the inputs and outputs. Change both lines in one pull request. Never put a
literal `ref` in a module source, and never use a tag or a branch as the value.

Roll back the module version. Fixing forward is preferred: a new module
version passes the plan policy, even if it changes the namespace, as long as the
canary policy keeps a namespace condition. A plain revert of the move to
`v0.2.0` is stopped. Its plan puts back an unconditioned
`cloudwatch:PutMetricData` on `"*"`, and the plan checks judge it with the
policies of `main`, which hold the namespace condition, so both plan checks
fail. Putting the old policy back in the same pull request does not help,
because the policies come from the base commit. A rollback needs two pull
requests, in this order:

- First pull request. Restore the plan policy: `policy/plan/iam.rego` and `iam_test.rego`,
   `spec/policy/plan_policy_spec.rb`, the two `plan-policies` requirements of
   the specs, and the two rule entries of this section. It changes only
   `policy/`, `spec/`, `openspec/` and `docs/`, so the plan checks run no plan
   and `conftest verify` in the `Terraform` job tests it.
- Second pull request. Move `module_ref` back to the commit of `v0.1.0`
   (`2ea83eaebbbd528d61875803761bb2b8db5983e8`) in both roots, with the specs
   and docs of that move. Its plan is judged by the restored policy, and apply
   on merge applies it to stage and then to prod.

## Apply on merge

Turns on `.github/workflows/apply.yml` (change `apply-on-merge`). After a pull
request that changes the Terraform is merged into `main`, the workflow applies
the Terraform of the merge commit to stage and then to prod. It runs on a push
to `main` that changes one of the relevant paths of the plan checks (the service
root, `bin/tf-plan-check`, `bin/package-lambda`, `.github/workflows/plan.yml`
and `docs/slos.yaml`), has no manual trigger, and needs nothing from you except
the approval of prod. It relies on settings that are in place: the environments
`stage` and `prod` each hold `AWS_DEPLOY_ROLE_ARN` and allow deployments from
`main` only, `prod` has a required reviewer, and the ruleset `main-protection`
requires both plan checks with a strict policy.

What runs, in this order in each job, and what stops it with nothing applied:

- The job checks the commit before the merge, checks out the tools (`bin/`,
  `policy/`) from that commit, and checks out the merge commit into `merge/`.
  The tools of the previous `main` judge the plan, so a merge cannot change the
  gate that judges it.
- It finds the one pull request merged into `main` whose merge commit is this
  commit, trying up to five times, ten seconds apart. No match, two matches or
  a re-run stops it.
- It compares the tree of the merge commit with the tree of the pull request
  head, and `apply.yml` and the lock file with the previous commit. A merge
  that changes `apply.yml` or the lock file applies nothing, so put such a
  change in its own pull request first.
- It plans `merge/infra/terraform/greeter-http` with the `release_tag` of the
  state of the environment and `root_ref` set to the merge commit. Nothing of
  the plan reaches the log; a failed step shows only its `Error:` lines, with
  ARNs and account numbers replaced by `REDACTED`.
- Three gates, in this order, all before any apply: the stateful-destroy gate
  (`bin/tf-plan-check --pull-request`; the label `allow-stateful-destroy` counts
  only when an admin or maintainer added it last, and not after the merge, so a
  label added after the merge is ignored), then the policy check (conftest, the
  same rules as the plan checks, judged by a separate step that fails on
  anything but `policy: pass`), then the digest check (the plan digest must be
  the one in the single plan comment of `github-actions[bot]`, which must name
  the head commit of the pull request).
- An empty plan writes a notice and applies nothing, and the job succeeds.
  Otherwise the job applies the saved plan and adds one line to its summary:
  `Applied <env>: pull request #<number>, plan-digest <digest>.`

Stage applies first, then prod. The prod job needs the stage job, and then waits
for approval: the reviewer of the `prod` environment approves the run in GitHub
after reading the stage summary. Later merges queue behind a run that waits for
that approval, one pending run at a time, until the reviewer approves or
rejects it.

Reading a stop. Each stop prints one fixed `::error::` line and the job summary
says more. `no merged pull request into main matches this commit` means the
push came from no merged pull request, or GitHub did not list it in five tries.
`this is a re-run; a re-run applies nothing` is the rule that a re-run applies
nothing, even of a failed job. `the merge commit does not have the tree of the
pull request head` means the branch was not up to date or the merge changed the
tree. `the plan gate of <env> failed` and `the policy check of <env> failed` are
read in the job summary, as in the plan checks. `the plan of <env> is not the
plan that was reviewed`, `there is not exactly one plan comment by the plan
workflow`, `the plan comment is not for the head commit of the pull request` and
`the plan comment has no single plan digest for <env>` come from the digest
check. `the apply of <env> failed` followed by `Error:` lines is a failed apply.

Recovery. After a failed gate or a digest mismatch nothing is applied. Open a
new pull request that touches the Terraform and it applies when it merges; its
plan, made against the real state, also holds the change that did not apply. A
change to a comment in `infra/terraform/greeter-http/main.tf` is enough.
There is no manual trigger and a re-run applies nothing. If stage applied and
prod then failed or was rejected, stage and prod differ until that next merge
applies both.

A change the CD roles lack permission for fails at the apply, not at a gate,
because no gate reads IAM. The fix is an IAM change in `infra/terraform/shared`
(see "Apply a change to the CD policies"), made in its own pull request, and a
partial apply is possible: the next merge plans from the real state.

Before you merge a Terraform pull request. If an earlier apply is still running
or waiting for the prod approval, the pull request was planned against state
that lacks it, and its digest check can fail after it merges. Let the earlier apply
finish, update the branch of the pull request so that it is planned again, and
only then merge.

Releases. Merge and apply an infrastructure change before you tag a release that
needs it. A release tag cut before a merged function setting (memory size,
timeout, environment, layers or role) has a root without that setting, so its CD
plan reads the difference as a revert and fails the release gate with a line
that ends `settings change only through apply on merge (runbook)`; nothing is
applied, and the way out is a new tag cut from a commit that holds the merge. A
tag cut before any other infrastructure merge (an alarm, SNS, logs) still fails
the gate with `apply from main first (runbook)`, and has the same way out. The
resource tags `Service` and `Environment` are another such change. A release tag
cut before the merge of `default-tags` (`v0.5.35` or older) has a root without
them, so its CD plan would remove the resource tags and fails the release gate:
on the function with the `settings change only through apply on merge (runbook)`
line, and on the other resources with `apply from main first (runbook)`. Nothing
is applied, and the way out is a new release tag cut from a commit that holds
the merge. The same happens to `restore-stage` when an apply on merge runs while a release is
in its gate, k6 or ZAP jobs: its plan fails its gate with the same line, nothing
is applied, and stage stays on the failed release with the run red. "Roll back
prod" gives the way out for a root that lacks an applied setting.

Tag keys. Each CD role may write only the tag keys `Service` and `Environment`
and has no permission to remove a resource tag. Adding a third tag key needs the
CD policies changed and applied first (see "Apply a change to the CD policies"),
or the apply fails with `AccessDenied`. Removing a tag key fails at the apply,
because neither role can untag, so it needs its own change that decides who
removes the resource tag.

When CD stops at the CI check. The `resolve` job of `cd.yml` waits up to 15
minutes for the CI run of the release and stops, with nothing deployed, on one
of four messages: `the CI run of this release was not found`, `the CI run of
this release did not succeed`, `the CI run of this release did not finish in 15
minutes` and `could not read the CI run of this release`. The whole run counts,
so a failed Contract Test stops the release too. After "did not succeed", open
the CI run of the tag, read the failing job, and re-run the failed jobs. After
"was not found", "did not finish" or "could not read", wait until the CI run of
the tag is green. Then check that the release exists:
`gh release view <tag> --repo greeterhq/greeter-http`. If it does not exist, the
`release` job did not succeed: re-running the failed jobs runs it again, and it
creates the release and sends the dispatch itself. If it exists and no new
CD run started, send the dispatch again by hand, with the tag in place of `<tag>`:

```text
gh api repos/greeterhq/greeter-http/dispatches -f event_type=deploy-release -f 'client_payload[tag]=<tag>'
```

Dispatch only a tag whose release exists. `resolve` checks the CI run again, so
a dispatch for a tag whose CI run is not green stops at the same message.

One maintainer. The plan comment is written by `github-actions[bot]`, which is
the token of any workflow in this repository, so anyone who can push a branch
can forge it; keep write access small. While there is one maintainer, the prod
approval is a deliberate pause and not a second person's review. The setting
"prevent self-review" on `prod` stays off, because it would block every prod
apply of the maintainer's own merge, and a required review rule for
`.github/workflows/`, `bin/` and `policy/` stays off, because it would block
every pull request. Turn both on when a second maintainer joins. A merge queue makes every run fail
closed, because its merge commit matches no pull request.
