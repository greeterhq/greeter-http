# Proposal

## Why

greeter-infra-modules v0.2.0 (commit `6377b585b18405b632073899bdedde424a66c958`)
limits the canary role's `cloudwatch:PutMetricData` to the namespace
`CloudWatchSynthetics`. greeter-http still composes v0.1.0 (commit
`2ea83eaebbbd528d61875803761bb2b8db5983e8`). The two CD roles already hold the
permission the move needs, `iam:PutRolePolicy` on their own canary role (change
`canary-role-policy-permission`, merged and applied in stage and prod).

The plan policy `iam-wildcard-resource` still allows `cloudwatch:PutMetricData`
on `Resource "*"` with no condition, so a later module version could drop the
namespace limit and the pull request plan would not notice. This change moves
both Terraform roots to v0.2.0 and makes the policy require the limit.

## What Changes

- **Module version in one place per root.** `infra/terraform/greeter-http/main.tf`
  (four modules) and `infra/terraform/shared/main.tf` (five modules) each get one
  line in a `locals` block, `module_ref = "6377b585b18405b632073899bdedde424a66c958" # v0.2.0`,
  and every module source ends in `?ref=${local.module_ref}`. No other line of
  either root changes, and neither lock file changes.
- **`policy/plan/iam.rego`.** `cloudwatch:putmetricdata` leaves the allowlist,
  which keeps four actions. A shared helper, used by `iam-wildcard-resource` and
  `iam-broad-resource`, says whether an action is permitted in a statement: it is
  on the allowlist, or it is `cloudwatch:PutMetricData` (any letter case) and the
  statement has `Condition.StringEquals` with the key `cloudwatch:namespace`
  and a value that is a non-empty string or a non-empty list of non-empty
  strings. Rule ids, message format and the count of ten rules stay as they are.
  The rule does not fix which namespace.
- **Tests first.** `spec/infra/terraform_root_spec.rb`,
  `spec/infra/terraform_shared_root_spec.rb`, `policy/plan/iam_test.rego` and
  `spec/policy/plan_policy_spec.rb` change, and the comments of three Terraform
  test files drop the module version.
- **Docs.** `.kiro/steering/terraform.md`, `infra/terraform/shared/policies/README.md`
  and `docs/runbooks/adopt-terraform.md` (module version, the namespace
  condition, the two-pull-request rollback, how to move to a later module
  version).
- **Spec deltas**, all MODIFIED: `terraform-stack`, `shared-iam-roles`,
  `plan-policies` (two requirements) and `slo-definitions`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `terraform-stack`: "The Terraform root composes the four modules for one
  environment" takes the `module_ref` local and the v0.2.0 commit.
- `shared-iam-roles`: "The shared root adopts the GitHub OIDC roles by import"
  takes the same local.
- `plan-policies`: "Plan policies in policy/plan deny unsafe table, key, log group
  and IAM settings" and "A broad Resource is denied for an action off the
  allowlist" take the four-action allowlist and the namespace condition; one new
  scenario, "PutMetricData on Resource star needs a namespace condition".
- `slo-definitions`: "The root's SLO alarm inputs match docs/slos.yaml" no longer
  names a module version.

## Non-goals

- Any change to greeter-infra-modules, the inventories, `docs/adr/0004`, the
  archive, either lock file, any `.tfvars` file or any other line of the two roots.
- Fixing which namespace the policy accepts. The module owns the value
  (`CloudWatchSynthetics`) and its own tests check it.
- Changing the CD policies or the shared roles in AWS. The shared root plan is
  expected to show no changes.
- A rule id, a message format, an eleventh rule, or a rule for any other action.
- Committing, merging, applying, cutting a release, editing `.talismanrc` or any
  command that reaches AWS.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and its
  lockfile do not change).
- Changed: the two `main.tf` files, `policy/plan/iam.rego`, `policy/plan/iam_test.rego`,
  the three spec files above, three Terraform test files (comments only) and the
  three docs. Both lock files and every `.tfvars` file stay as they are.
- AWS, applied by the merge: in stage and in prod, one in-place update of
  `module.observability.aws_iam_role_policy.canary` (the canary role's inline
  policy `canary-permissions`). Expected plan, each environment: 0 to add, 1 to
  change, 0 to destroy. The `github-oidc-role` module is identical in v0.1.0 and
  v0.2.0, so the shared root plan shows no changes.
- Merging starts apply on merge (the service root changes). Stage applies
  first, then prod after the reviewer approves.
- Until prod is applied, the nightly drift run fails on the policy check
  (design.md D4). The next release has to be cut from a commit that holds this
  merge (design.md D6).
- `.talismanrc` holds checksums for most of the files this change touches; the
  user updates it before the commit (design.md, "Files that need the user").
