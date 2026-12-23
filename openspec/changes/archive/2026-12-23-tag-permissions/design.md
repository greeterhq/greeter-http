# Design

## Context

See proposal.md for why. Facts this design depends on:

- **Today's CD policies** (`infra/terraform/shared/policies/cd-deploy-<env>.json`)
  hold read statements, `LambdaDeploy`, `PassFunctionRole`, `KmsForLambda`,
  `KmsGrantForLambda` and the state statements. None allows a tag write.
  Without whitespace they have 5,872 characters (stage) and 5,848 (prod).
- **Checks that pin the policies today:**
  - `spec/support/cd_deploy_policy_check.rb` (used by
    `spec/infra/cd_deploy_policy_spec.rb`): `WRITES` lists every write action a
    policy may hold, `foreign_names` fails any ARN that is not one of the
    environment's resources, and `other_environment` fails any ARN of the
    other environment.
  - `spec/support/slo_iam_check.rb` (used by `spec/infra/slo_iam_spec.rb`):
    `other_cloudwatch` fails any `cloudwatch:` action outside
    `CloudWatchAlarms`, `CloudWatchDescribeAlarms` and `CloudWatchSloDashboard`.
    `cloudwatch:TagResource` in `TagOwnResources` would fail it, so this file
    changes too.
  - `spec/support/drift_policy_check.rb` reads `READS` and the resources of
    `CdDeployPolicyCheck`, and compares only `CloudWatchDescribeAlarms` with
    the CD policies. New CD statements do not affect it, and the drift policy
    is unchanged.
  - The shared root's validations (`variables.tf`) reject only `Resource "*"`
    outside T4, `iam:PassRole` outside T5, wildcard actions, `NotAction` and
    `NotResource`. None rejects a tag statement, so
    `infra/terraform/shared/tests/` needs no change.
  - No check measures the policy size today (`git grep` for `10240` finds
    nothing in this repository's code). This change adds the check (task 1.1).
- **Resources that take tags**, from the inventories
  (`infra/terraform/inventory/greeter-http-<env>.json`): the function, 2 IAM
  roles, the KMS key, the table, 2 log groups, the topic, 9 alarms, the canary
  bucket, the canary, the API and its `$default` stage. The dashboard, layer,
  inline policies, integration, route, Lambda permission and bucket
  sub-resources take no tags.

### The permission tests

Two tests ran on throwaway resources (not in this repository's environments).
The throwaway API id and bucket name are left out below.

`tmp/tag-test.txt` (first test). Its last line is
`STOP: the tag test did not give the expected results`; this design uses it for
two facts only.

| Case | Result |
|---|---|
| API tags, session allows POST only | denied: `not authorized to perform: apigateway:PATCH on resource: arn:aws:apigateway:eu-west-2::/apis/<api> because no session policy allows the apigateway:PATCH action` |
| `$default` stage tags, POST only | denied, same message for `.../apis/<api>/stages/$default` |
| API tags with POST and PATCH | denied: `not authorized to perform: apigateway:POST on resource: arn:aws:apigateway:eu-west-2::/tags/arn:aws:apigateway:eu-west-2::/apis/<api> because no session policy allows the apigateway:POST action` |
| `$default` stage tags with POST and PATCH | denied, same message for the stage's `/tags/` ARN |
| Bucket tags with `s3:TagResource` | `allowed` |
| Bucket, another tag key | denied: `not authorized to perform: s3:TagResource on resource: "arn:aws:s3:::<bucket>"` |

Fact 1: `s3:TagResource` on the bucket ARN works, and refuses another tag key.
Fact 2: one API Gateway tag request needs both `apigateway:PATCH` on the API or
stage and `apigateway:POST` on `/tags/<ARN>`. The messages print the `/tags/`
resource with the ARN as it is, not URL-encoded. In that
test the session policy named the `/tags/` ARNs in URL-encoded form, with both
conditions of D4. PATCH was accepted and POST was denied.

`tmp/tag-test-2.txt` (second test). Its last line is
`TAG TEST PASSED: plain-condition`. Its results:

| Case | Result |
|---|---|
| plain-condition: API tags | `allowed` |
| plain-condition: stage tags | `allowed` |
| plain-condition: API with an extra tag key | denied: `not authorized to perform: apigateway:PATCH on resource: arn:aws:apigateway:eu-west-2::/apis/<api> because no session policy allows the apigateway:PATCH action` |
| plain-condition: stage with an extra tag key | denied, same message for `.../apis/<api>/stages/$default` |
| plain-condition: API setting change (UpdateApi) | denied: `not authorized to perform: apigateway:PATCH on resource: arn:aws:apigateway:eu-west-2::/apis/<api> because no session policy allows the apigateway:PATCH action` |

So the form that passed is: the `/tags/` ARN as it is, with both conditions.
The URL-encoded form with the same conditions was denied in the first test, so
this design does not use it. The forms without a condition were not tried,
because the first form of the second test passed.

## Goals / Non-Goals

**Goals:**
- Each CD role can write `Service` and `Environment` on its own environment's
  resources, so that `default-tags` applies.
- The checks fail on any wider grant: another environment, another tag key, an
  untag action, a wildcard, or a missing condition.

**Non-Goals:** see proposal.md.

## Decisions

**D1. `TagOwnResources`.** Effect `Allow`, exactly `lambda:TagResource`,
`iam:TagRole`, `kms:TagResource`, `dynamodb:TagResource`, `logs:TagResource`,
`sns:TagResource`, `cloudwatch:TagResource`, `synthetics:TagResource` and
`s3:TagResource`, on exactly 19 ARNs of the environment, taken from the
inventories as `CdDeployPolicyCheck.resources` does: the function, 2 IAM roles,
the KMS key, the table, 2 log groups (the ARN without `:*`), the topic, 9
alarms, the canary bucket (without `/*`) and the canary. No wildcard.

**D2. `TagApiPatch`.** Only `apigateway:PATCH`, on exactly the API ARN
(`arn:aws:apigateway:eu-west-2::/apis/<api>`) and its `$default` stage
(`.../apis/<api>/stages/$default`). Stage: `lt3r6l2x4k`; prod: `dhsuw1brrc`.

**D3. `TagApi`.** Only `apigateway:POST`, on exactly two ARNs:
`arn:aws:apigateway:eu-west-2::/tags/` followed by each of the two ARNs of D2,
as they are. The second test passed the form "plain-condition", so `TagApi`
carries both conditions of D4. The URL-encoded form is not used (see above).
`apigateway:PATCH` was needed: the first test shows a tag request needs both
actions, so `TagApiPatch` is part of this change.

**D4. Conditions.** All three statements carry
`"ForAllValues:StringEquals": {"aws:TagKeys": ["Service", "Environment"]}` and
`"Null": {"aws:TagKeys": "false"}`. `ForAllValues` is also true when a request
has no tag keys, so without the `Null` part `apigateway:PATCH` would also allow
changes to the API settings; the second test's `UpdateApi` denial shows the
pair blocks that.

**D5. No untag, no bucket tagging, no `apigateway:*`.** `s3:PutBucketTagging`
replaces all tags and has no tag key condition. The user removes a tag from
`main`.

**D6. No permission for resources without tags** (dashboard, layer, inline
policies, integration, route, Lambda permission, bucket sub-resources). The
drift and plan roles do not change.

**D7. Size.** Trial policies built from the real files and inventories have
8,664 characters (stage) and 8,623 (prod) without whitespace, against the
10,240 limit for an inline role policy. A new example keeps each file below the
limit (scenario "Each policy stays under the IAM size limit").

**D8. Apply.** Merging starts no apply run, because no path that triggers
`apply.yml` changes. The user applies the shared root from `main` and reviews
the plan by eye (runbook "Apply a change to the CD policies"): `0 to add, 2 to
change, 0 to destroy`, only the `policy` of
`module.cd_stage_role.aws_iam_role_policy.this` and
`module.cd_prod_role.aws_iam_role_policy.this`. `default-tags` must not merge
before that apply, or its apply fails with `AccessDenied` on the first tag
call. Rollback: revert the change on `main` and apply again.

**D9. Checks.** The red tests extend the existing check module rather than add
a Terraform validation. The tagged examples run on the
real files. The failure cases run on copies of an expected policy built in the
spec (as `spec/infra/slo_iam_spec.rb` does), so they pass as soon as the check
exists: they show the check fails, they are not the red tests. Two of the four
tagged examples on the real files are red: the taggable resources and the two
tag keys. The other two (no untag action, the size limit) already pass on
today's files and guard against a later change.

## Risks

- **Other services were not tested.** Only API Gateway and S3 were tested. For
  Lambda, IAM, KMS, DynamoDB, Logs, SNS, CloudWatch and Synthetics, support for
  the `aws:TagKeys` condition on the tag action rests on the AWS service
  authorization reference, not on a test. If a service does not supply
  `aws:TagKeys` for its tag action, the condition fails closed: the apply fails
  with `AccessDenied` on that resource, and nothing is tagged wrongly. The fix
  is to name the action in CloudTrail and decide then; it is not widened here.
  The first apply of `default-tags` is the test.
- **The apply of this change is manual.** A plan that differs from the
  expected two policy changes is not applied.

## Security review

**S1. A CD role tags a resource of the other environment.**
- Risk: a stage token tags or retags a prod resource, or the reverse.
- Control: every ARN of the three statements is named from that
  environment's inventory; no wildcard, no `*` in an action, and no ARN of the
  other environment (by ARN or by its `greeter-http-<env>` name).
- Test: examples tagged `every-taggable-resource-of-the-environment-can-be-tagged`
  on both real files, and the failure examples "fails for a resource of the
  other environment" and "fails for a wildcard resource" in
  `spec/infra/cd_deploy_policy_spec.rb`.

**S2. API setting changes through `apigateway:PATCH`.**
- Risk: PATCH on the API or stage also allows `UpdateApi` and `UpdateStage`
  (CORS, access logging, throttling, stage settings). `ForAllValues:StringEquals`
  on `aws:TagKeys` is true for a request with no tag keys, so it alone would
  allow them.
- Control: the `Null` condition `aws:TagKeys` `false` in `TagApiPatch`
  requires tag keys in the request. The second test's `UpdateApi` case was
  denied.
- Test: the tagged example of scenario
  `tag-writes-are-limited-to-the-two-tag-keys` on the real files, and the
  failure example "fails when the Null condition is missing". Residual: the
  test covered `UpdateApi` only, not `UpdateStage`, and the rspec check proves
  the condition is present, not how AWS evaluates every PATCH request.

**S3. What `apigateway:POST` on `/tags/` allows by itself.**
- Risk: `apigateway:POST` is also the action that creates APIs, stages and
  routes on other paths. Allowed too widely, it would let a CD role create
  API resources.
- Control: `TagApi` names only the two `/tags/` ARNs of the environment's API
  and stage, and carries both conditions. No `apigateway:POST` is allowed on
  any other resource, and `apigateway:*` is not allowed. The tag request also
  needs PATCH, which has both conditions (first test). Residual: the second
  test's extra-key denials name `apigateway:PATCH`, so they do not show that
  the conditions on POST alone are enforced; they are present as defence in
  depth.
- Test: scenario `every-taggable-resource-of-the-environment-can-be-tagged`
  (exact resources, plain form), scenario
  `no-untag-action-and-no-s3-putbuckettagging` (only GET, PATCH and POST), and
  the failure example "fails for a /tags/ ARN in URL-encoded form".

**S4. Tag keys outside `Service` and `Environment`.**
- Risk: a CD role writes any other tag key on its resources (for example a key
  that a later tag-based policy trusts).
- Control: `ForAllValues:StringEquals` `aws:TagKeys` `["Service",
  "Environment"]` with `Null` `false` on all three statements. AWS tests: S3
  refuses another key; the API refuses an extra key on the API and the stage.
  For the other eight services the condition is untested (Risks).
- Test: scenario `tag-writes-are-limited-to-the-two-tag-keys` on the real
  files, and the failure examples "fails for a third tag key" and "fails when
  the ForAllValues condition is missing".

**S5. Overwriting an existing `Service` or `Environment` tag.**
- Risk: a CD role can change the value of either key on its own resources
  (`Service=other`). The permission limits keys, not values.
- Control: none in the policy, by decision: a condition on values would need an
  `aws:RequestTag/<key>` per key and would block a legitimate change of a
  value from `default-tags`. The blast radius is the role's own environment
  (S1). A later drift plan shows the tag difference. No policy in this
  repository grants access by tag (S6), so a changed value grants nothing.
- Test: none, accepted. S1 proves the scope.

**S6. Tag-based access control.**
- Risk: tag write permission becomes privilege escalation wherever a policy
  allows by tag, for example `iam:TagRole` on a role that a condition trusts by
  tag.
- Control: `git grep` of this repository (workflows, policies, Terraform,
  `bin/`, `infra/`, excluding `.git`, `tmp/`, `vendor/` and archived changes)
  for `aws:ResourceTag`, `aws:RequestTag`, `aws:PrincipalTag`, `aws:TagKeys`,
  `ResourceTag/` and `PrincipalTag/` found no use before this change. No policy
  here uses tags for access. Policies in other repositories or the account
  (SCPs, permission boundaries, the modules) were not checked from here. This
  change adds `aws:TagKeys` only as a limiting condition in the three new
  statements.
- Test: none can prove it in AWS from this repository. The scenario
  `tag-writes-are-limited-to-the-two-tag-keys` fails if any other statement
  allows a tag action.

**S7. The size limit.**
- Risk: an inline role policy over 10,240 characters without whitespace is
  rejected by IAM at apply, after the merge.
- Control: 8,664 (stage) and 8,623 (prod) in the trial, a margin of about 1,560.
  The next addition that adds more than that needs a managed policy or a
  split.
- Test: the tagged example of scenario
  `each-policy-stays-under-the-iam-size-limit`.
