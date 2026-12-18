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

1. Check that only `main` and release tags can use the CD roles. For each of
   `stage` and `prod`, run
   `gh api repos/greeterhq/greeter-http/environments/<env> --jq .deployment_branch_policy`
   and
   `gh api repos/greeterhq/greeter-http/environments/<env>/deployment-branch-policies --jq '[.branch_policies[] | {name, type}]'`.
   These calls reach GitHub, not AWS.
   Check: `custom_branch_policies` is `true`, and the policies are exactly
   `{"name":"main","type":"branch"}` and `{"name":"v*","type":"tag"}` for both
   environments.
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
   Check: every allowed case shows `allowed` and every sample case shows
   `implicitDeny`.
   If it fails: an unexpected `implicitDeny` on a read means the policy misses
   that action: add it to the policy file in a branch and go through steps 2 to 5
   again. An unexpected `allowed` means the policy is too wide: roll back as in
   step 5 and fix the file.

7. Remove the plan files: `rm -f "$PWD/tmp/shared.tfplan" "$PWD/tmp/plan-shared.json"`.
   Check: neither file exists.
   If it fails: delete them by hand.

## After both cutovers

Leave `cd.yml` disabled. Enable it again only after `deploy-with-terraform` has
merged and the shared roles are applied (`gh workflow enable cd.yml`). Keep the
snapshot and watch files under `tmp/` as evidence until then.
