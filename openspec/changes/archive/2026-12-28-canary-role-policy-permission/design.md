## Context

The two CD roles are scoped to what a Terraform deploy of
`infra/terraform/greeter-http` does (shared-iam-roles; `policies/README.md`).
Apply-on-merge design D9 says a merged change that needs a permission the CD
roles lack fails at the apply with `AccessDenied`, and that the fix is an IAM
change to `cd-deploy-stage.json` and `cd-deploy-prod.json`, applied from the
shared root in its own pull request before the change that needs it.

greeter-infra-modules v0.2.0 changes
`module.observability.aws_iam_role_policy.canary`: `cloudwatch:PutMetricData`
moves into its own statement with the condition `cloudwatch:namespace`
`CloudWatchSynthetics` (`git -C ../greeter-infra-modules diff v0.1.0 v0.2.0 --
modules/observability/main.tf`). That is an in-place update of an inline
policy, which needs `iam:PutRolePolicy` on the canary role. The policy is named
`canary-permissions`. The stage plan and the prod plan each show one change.

Facts read from the repository for this design:

- The canary roles are `canary.ExecutionRoleArn` of
  `infra/terraform/inventory/greeter-http-<env>.json`:
  `arn:aws:iam::757721680185:role/greeter-http-stage-CanaryRole-OWGmjXYfjgmp`
  and
  `arn:aws:iam::757721680185:role/greeter-http-prod-CanaryRole-tdg3M0QQPhC1`.
  Both are already in `IamRead` and in `TagOwnResources`.
- Each canary role's trust policy allows only `lambda.amazonaws.com` to assume
  it (`roles` in the inventory), and has no attached managed policy.
- The two files have 8,664 (stage) and 8,623 (prod) characters without
  whitespace now. The new statement adds 166 and 165, so 8,831 and 8,789, under
  the limit of 10,240.

## Goals / Non-Goals

**Goals**

- Each CD role can write the inline policy of its own environment's canary role,
  and of no other role.
- The permission is applied from the shared root before the move to v0.2.0.
- A spec fails if the statement is missing, repeated, wider or conditioned, or
  if another statement gains `iam:PutRolePolicy` or another IAM write.

**Non-Goals**

- Moving greeter-http to v0.2.0, or any module version change.
- Any other IAM write, or any permission on the function role.
- A permissions boundary on the canary role (S5).
- Changing `drift.json`, `slo-report.json`, `variables.tf`, `main.tf` or
  `shared.tfvars`.

## Decisions

### D1. One statement, directly after `IamRead`

In each of `cd-deploy-stage.json` and `cd-deploy-prod.json`, insert directly
after the statement `IamRead`:

```json
{
  "Sid": "PutCanaryRolePolicy",
  "Effect": "Allow",
  "Action": [
    "iam:PutRolePolicy"
  ],
  "Resource": [
    "<canary.ExecutionRoleArn of the environment's inventory>"
  ]
}
```

- Stage: `arn:aws:iam::757721680185:role/greeter-http-stage-CanaryRole-OWGmjXYfjgmp`.
- Prod: `arn:aws:iam::757721680185:role/greeter-http-prod-CanaryRole-tdg3M0QQPhC1`.
- `Resource` is a list with exactly one ARN, written as the other statements
  write theirs.
- No `Condition`. IAM has no condition key for the policy name in
  `PutRolePolicy`, so the grant cannot be limited to `canary-permissions`. The
  resource is the only limit.
- No other statement changes. `git diff` of each file shows only this
  statement.

### D2. Nothing else is granted

Not added: `iam:AttachRolePolicy`, `iam:UpdateAssumeRolePolicy`,
`iam:DeleteRolePolicy`, `iam:CreateRole`, `iam:PutRolePermissionsBoundary`, any
`iam:PassRole` for a canary role, and any permission on the function role. The
function role is not in the resource list: v0.2.0 does not change its policy.
`PassFunctionRole` stays as T5 requires (T5 validates `iam:PassRole` only).

### D3. Files that do not change

`drift.json`, `slo-report.json`, `variables.tf`, `main.tf`, `shared.tfvars` and
every module version stay as they are. The variable validations still pass on
the new statement: T4 (no `Resource "*"`), T5 (it has no `iam:PassRole`), no
wildcard action, no `NotAction` or `NotResource`, and the path rule. The drift
role and the plan role read `drift.json`, which has no `iam:PutRolePolicy`, so
they stay read-only.

### D4. The spec delta

One MODIFIED requirement of `shared-iam-roles`, "Each CD role's policy allows a
Terraform deploy of its own environment and nothing more", copied in full with
all nine existing scenarios and their names:

- The requirement text lists "writing its canary role's inline policy" among
  what a deploy may do. To stay at 500 characters or fewer (494 with line breaks
  read as spaces), "tagging with `Service` and `Environment` only" becomes
  "tagging". The requirement "Each CD role can tag only its own environment's
  resources with Service and Environment" states the tag keys, so nothing is
  lost.
- "Lambda updates are limited to its own function": the other write actions
  gain `iam:PutRolePolicy` in `PutCanaryRolePolicy`.
- "No delete, create or wildcard action is allowed": `iam:PutRolePolicy` joins
  the exceptions, only as the new scenario allows.
- New scenario "Role policy writes are limited to its own canary role": each
  CD policy has exactly one statement `PutCanaryRolePolicy`, with Effect
  `Allow`, exactly the action `iam:PutRolePolicy`, exactly one resource (its own
  environment's canary role ARN) and no `Condition`; no other statement names
  `iam:PutRolePolicy`; and the only other IAM write actions in the policy are
  `iam:PassRole` and `iam:TagRole`.

I read the other specs for a contradiction and found none. The requirement
"PassRole is limited to its own function role (T5)" says `iam:PassRole` is
never used with a canary role, and this change does not add it.
`slo-iam-policies` concerns CloudWatch actions only.

### D5. README and runbook

`infra/terraform/shared/policies/README.md`:

- A row `PutCanaryRolePolicy` in the Sid table, after `IamRead`: `iam:PutRolePolicy`
  on the environment's canary role only, no condition because the action has no
  policy-name condition key, so that a module update of the canary's inline
  policy applies in place (greeter-infra-modules v0.2.0).
- The paragraph "It cannot create or delete any resource, and it changes no
  other attribute of one. Every other change to the alarms, the dashboard, the
  canary, the table and the other resources is made by the user from main" is
  corrected: besides the function's code and configuration and the tags, the
  role writes the inline policies of its own canary role. It changes no other
  attribute, and every other change is still made by the user from main. The
  residual risk of S1 is stated there, including that the nightly drift run does
  not show a second inline policy.
- The `PassFunctionRole` row says "No canary role: CD never updates the
  canary". It stays true for `iam:PassRole` and for the canary itself, and gets
  a clause that the role may write the canary role's inline policy (not pass
  it).
- The row for `spec/infra/cd_deploy_policy_spec.rb` in "How the policy files are
  checked" lists `iam:PutRolePolicy` among the exceptions and the new statement
  check.

`docs/runbooks/adopt-terraform.md`, "Apply a change to the CD policies":

- The current example becomes `canary-role-policy-permission`: each CD role gets
  `PutCanaryRolePolicy`. `tag-permissions` and `read-composite-alarms` stay as
  earlier examples, because step 2 still names what their diffs added and step 4
  still belongs to `read-composite-alarms`.
- Step 1 keeps `0 to add, 2 to change, 0 to destroy`.
- Step 2 says each diff only adds the statement `PutCanaryRolePolicy`, with
  `iam:PutRolePolicy` on exactly that environment's canary role, no `Condition`,
  no statement removed or changed, and no function role, no `*` and no other
  IAM write in it.
- Step 4 says it applies only to `read-composite-alarms`; for any other change,
  including `tag-permissions` and this one, skip to step 5.
- The paragraph about a Terraform change that needs a new CD permission says
  that the change moving greeter-http to greeter-infra-modules v0.2.0 must not
  merge before the apply of step 3 succeeds.
- Every numbered step keeps its Check and If it fails lines, every file stays
  under `tmp/`, and every command that an existing test checks stays
  (`TFS plan -var-file=shared.tfvars -out="$PWD/tmp/shared.tfplan"` and the
  others under "Apply a change to the CD policies" and "Adopt the shared
  roles").

### D6. Test plan

`spec/support/cd_deploy_policy_check.rb`:

- `WRITES` and `ALLOWED_FORBIDDEN` accept `iam:PutRolePolicy`. The checks
  `lambda_updates` and `no_delete_create_or_wildcard` then accept the new
  statement; `canary_role_policy` is what limits it.
- Constants `CANARY_SID = 'PutCanaryRolePolicy'`, `CANARY_ACTION =
  'iam:PutRolePolicy'` and `IAM_WRITES_BESIDES_CANARY = %w[iam:PassRole
  iam:TagRole]`, and a method `expected_canary_statement(environment)` that
  returns the statement of D1 with the resource
  `inventory(environment).fetch('canary').fetch('ExecutionRoleArn')`.
- `canary_role_policy(environment, policy = policy(environment))` returns an
  array of problems, each naming the file, the Sid and the wrong item, and
  never raises: with no file or an empty policy it returns `missing` (the file
  name) or the message that the statement is missing. It reports:
  - `<file>: statement PutCanaryRolePolicy is missing`;
  - `<file>: PutCanaryRolePolicy occurs 2 times`;
  - an Effect other than `Allow`;
  - each extra, missing or repeated action and resource, through
    `list_problems`, with the hint for a wildcard resource and for a resource
    of the other environment;
  - a `Condition` key of any kind;
  - any other statement that names `iam:PutRolePolicy` (by `File.fnmatch?`, so
    `iam:Put*` and `iam:*` count);
  - any other statement with an IAM write other than `iam:PassRole` and
    `iam:TagRole` (an `iam:` action whose name does not start with `Get` or
    `List`), unless it is reported by the previous item, so each problem
    appears once.

`spec/infra/cd_deploy_policy_spec.rb`:

- One tagged example, `requirement:
  'each-cd-role-s-policy-allows-a-terraform-deploy-of-its-own-environment-and-nothing-more'`,
  `scenario: 'role-policy-writes-are-limited-to-its-own-canary-role'`:
  `expect(problems(:canary_role_policy)).to eq([])` on both real files. The
  tags of every existing example stay.
- A `describe 'the failure path of the canary role policy statement, on copies
  of the expected content'`, with untagged examples on copies of an expected
  policy (the statement of `expected_canary_statement`, plus the three tag
  statements where a helper needs them). Each case changes one thing, for both
  environments, and expects exactly one message naming the file, the Sid and
  the item (`contain_exactly`):
  - statement missing (also with the policy `{}`), without raising;
  - statement twice;
  - Effect `Deny`;
  - the function role added to `Resource`;
  - the other environment's canary role added to `Resource`;
  - `Resource` `"*"` added;
  - an extra action in the statement;
  - a `Condition`;
  - `iam:PutRolePolicy` in another statement, and `iam:*` in another statement;
  - `iam:AttachRolePolicy`, `iam:UpdateAssumeRolePolicy` and
    `iam:DeleteRolePolicy`, each in another statement.
- One example that the expected content has no problem.

State before the implementation: exactly one example fails, the tagged one. Its
expectation failure lists `statement PutCanaryRolePolicy is missing` for
`cd-deploy-prod.json` and for `cd-deploy-stage.json`. These examples pass from
the start: every existing example (the new `WRITES` and `ALLOWED_FORBIDDEN`
entries only widen what those checks accept), all the failure-path examples
and the example on the expected content, because they run on copies built from
the check's constants and the inventories, not on the policy files. They show
that the check fails for a wrong policy; they are not the red test. This is the
same split as `tag-permissions`.

### D7. Rollback

Revert the change on `main`, then apply the shared root again as "Apply a
change to the CD policies" says (plan, review by eye, apply). The plan then
shows `0 to add, 2 to change, 0 to destroy`, each diff only removing
`PutCanaryRolePolicy`. If greeter-http already runs on v0.2.0 and its canary
policy is applied, nothing breaks; only a later in-place update of that policy
would need the permission again.

After the merge, the user (not the agent) applies the shared root from `main`.
Only then may the change that moves greeter-http to v0.2.0 merge.

## Security considerations

This is the review of `.kiro/steering/security-review.md`. The change edits
two IAM policy files, specs and docs, and no handler code, so only the IAM scope
item has a finding.

| Item | Result |
|---|---|
| OWASP API Top 10, input reflection, error leakage, log injection | Not applicable: no handler, request or log code changes. |
| Dependency confusion on greeter-core | Not applicable: no dependency changes; greeter-core is not touched. |
| IAM scope | One finding, S1 to S4. |
| New tooling that sends traffic, new tokens or secrets, telemetry, third-party actions, event payloads (Wave 1 additions) | Not applicable: none added. |

### S1. `iam:PutRolePolicy` is a permissions management action

Whoever holds a CD role could give the canary role any permission, or break the
canary by replacing its policy, or add a second inline policy under another name
(the action has no condition key for the policy name).

What the holder cannot do with it, checked against the policy files and the
inventories:

- Pass or assume the canary role. The only `iam:PassRole` is `PassFunctionRole`,
  on the function role, with `iam:PassedToService` `lambda.amazonaws.com` (T5,
  enforced on every plan). Neither file allows `sts:AssumeRole`.
- Change its trust policy: neither file allows `iam:UpdateAssumeRolePolicy`.
  The trust policy allows only `lambda.amazonaws.com`.
- Update the canary or its code: the only `synthetics:` actions are
  `GetCanary`, `ListTagsForResource` (`CanaryRead`) and `TagResource`
  (`TagOwnResources`). There is no `UpdateCanary`, `StartCanary`,
  `CreateCanary` or `DeleteCanary`.
- Write to the canary's artifacts bucket: `CanaryBucketRead` has only
  `s3:ListBucket` and `Get*` actions, and `s3:PutObject` covers only the two
  state keys of its environment.
- Run its own code as the canary role through the grant. `lambda:UpdateFunctionCode`
  and `lambda:UpdateFunctionConfiguration` apply to its own function only,
  whose role is the function role, and the policy has no `lambda:CreateFunction`
  or `lambda:InvokeFunction`. A function cannot be given the canary role
  without `iam:PassRole` for it.
- Use tags as an access control path: `iam:TagRole` on the canary role already
  exists, limited to the keys `Service` and `Environment`, and no inventory
  policy uses `aws:PrincipalTag` or `aws:ResourceTag` conditions.

The grant is therefore a permission without a way to exercise it: it changes
what the canary role is allowed to do, but a CD role cannot run anything as
that role. What it can do is break the canary: a replaced policy makes the
canary fail and `CanarySuccessAlarm` shows it, because it treats missing data
as breaching. (The SLO alarms use the API's own request metrics, so they do not
show it.) A changed `canary-permissions` appears in the nightly drift plan, and
the next apply of the service root restores it.

A second inline policy under another name does not appear in the drift plan, and
no apply removes it. The module manages the one policy with
`aws_iam_role_policy`, and has no `inline_policy` block and no
`aws_iam_role_policies_exclusive`, so Terraform does not look at other inline
policies of the role. Only CloudTrail shows it, as `PutRolePolicy` on the canary
role. This risk is accepted, because a CD role cannot run anything as the canary
role. S5 names what would close it.

### S2. Who can hold a CD role

A CD role is assumed only from its own GitHub environment: the trust policy has
one subject, `repo:greeterhq@343557488/greeter-http@1411751625:environment:<env>`.
CD jobs run only on `main` (the deployment branch policies are checked in
"Adopt the shared roles", step 1), and `prod` needs the approval of its
reviewer. The CD roles already hold `lambda:UpdateFunctionCode` on their
function, which runs code as the function role, so this holder is already
trusted with more than the canary role's permissions. The canary role holds
`s3:PutObject` and `s3:GetObject` on its own bucket, `cloudwatch:PutMetricData`,
the three log actions on `cwsyn-*` log groups and `kms:Decrypt` and
`kms:GenerateDataKey` on its environment's key.

### S3. Alternatives rejected

- **Apply the service root by hand with v0.2.0.** A hand apply writes the state
  of a commit that no release has. The drift run would fail until the next
  release or apply, because the state records the older commit. It also makes
  the user's local credentials part of the deploy path.
- **`iam:PutRolePolicy` on every role, or on `role/greeter-http-*`.** It would
  include the function role (which the function runs as, so a holder could give
  its own code any permission) and the CD roles themselves. The one canary role
  is all that the v0.2.0 update needs.

### S4. Scope held by the specs

The new scenario fails the spec when the statement is wider, conditioned,
repeated or missing, when another statement names `iam:PutRolePolicy`, and when
any other IAM write (`iam:AttachRolePolicy`, `iam:UpdateAssumeRolePolicy`,
`iam:DeleteRolePolicy`, and so on) appears. The size limit scenario of
`tag-permissions` still applies.

### S5. A later change: a permissions boundary

A permissions boundary on each canary role would cap what any inline policy on
it can grant, whoever writes it. It needs `iam:PutRolePermissionsBoundary`
for whoever sets it and a change to the module's role. An
`aws_iam_role_policies_exclusive` resource in the module would show an extra
inline policy as drift and remove it at the next apply. Both are recorded here as
possible later changes and are not part of this one.

## Risks / Trade-offs

- **The grant cannot be narrowed to one policy name.** The resource ARN is the
  only limit (D1). The residual risk is S1, including that the drift run does not
  show a second inline policy; the mitigations are S2 and the later changes of S5.
- **The permission is applied by hand.** Merging starts no apply run. If the
  change that moves greeter-http to v0.2.0 merges first, its apply fails with
  `AccessDenied` on `iam:PutRolePolicy`, and the fix is this apply followed by
  the next merge that touches the service root (apply-on-merge design D10). The
  runbook states the order.
- **The README text about "no other attribute" is wrong after this change** and
  is corrected in the same change (D5).

## Migration Plan

1. Merge this change (after review).
2. The user applies the shared root from `main`: plan, review by eye, apply, as
   the runbook says.
3. Only after that apply succeeds may the change that moves greeter-http to
   greeter-infra-modules v0.2.0 merge.

Rollback: D7.

## Open Questions

None.
