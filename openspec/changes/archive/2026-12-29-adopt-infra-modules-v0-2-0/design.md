## Context

greeter-infra-modules v0.2.0 is commit `6377b585b18405b632073899bdedde424a66c958`
(`git -C ../greeter-infra-modules rev-parse v0.2.0^{commit}`). v0.1.0 is
`2ea83eaebbbd528d61875803761bb2b8db5983e8`. Both roots in greeter-http use v0.1.0
with the commit written in every module source: four sources in
`infra/terraform/greeter-http/main.tf`, five in `infra/terraform/shared/main.tf`.

Facts read from the module repository for this design
(`git diff v0.1.0 v0.2.0 -- modules`, and `git show v0.2.0:<path>`):

- The release changes two files under `modules/`: `modules/observability/main.tf`
  and one test of that module. In `aws_iam_role_policy.canary`
  (name `canary-permissions`), `cloudwatch:PutMetricData` leaves the statement it
  shared with `s3:ListAllMyBuckets` and gets its own statement with
  `Condition = { StringEquals = { "cloudwatch:namespace" = "CloudWatchSynthetics" } }`.
  The policy goes from four statements to five. `Resource` stays `"*"` for both.
- No `variables.tf` and no `outputs.tf` of any module changes. The module
  `github-oidc-role` has no diff at all (0 lines). The other three modules used by
  the service root (`kms-key`, `dynamodb-counter`, `lambda-http-api`) are
  unchanged. No resource is added or removed, so the 33 import targets of the
  service root stay valid.
- The canary alarm `CanarySuccessAlarm` reads namespace `CloudWatchSynthetics`,
  metric `SuccessPercent`, period 300, one evaluation period, and
  `treat_missing_data = "breaching"`.
- The module repository has its own `policy/iam.rego` with the same idea (a
  namespace condition on `PutMetricData`). It is not a copy of this repository's
  rule: it keeps `cloudwatch:GetMetricData` on its allowlist and compares actions
  case-sensitively. This change writes the greeter-http rule on its own terms
  (D3).

Facts read from this repository: the CD roles hold `iam:PutRolePolicy` on their own
canary role (`PutCanaryRolePolicy`, `infra/terraform/shared/policies/README.md`).
`.github/workflows/plan.yml`, `apply.yml`, `drift.yml` and `cd.yml` decide D4 to D6
(read below). greeter-core is not involved.

## Goals / Non-Goals

**Goals**

- Both roots compose v0.2.0, with the version written once per root.
- The plan policy accepts the v0.2.0 canary policy and rejects an unconditioned
  `cloudwatch:PutMetricData` on `Resource "*"`.
- The order of the merge, the applies and the drift run, the rollback and the
  effect on release tags are written down and checked against the workflows.

**Non-Goals**: see proposal.md.

## Decisions

### D1. One `module_ref` local per root

Each root's `main.tf` gets a separate, small `locals` block (the service root
already has a `locals` block for the SLO inputs; the new block is not merged into it,
so the SLO comment keeps describing only the SLO inputs). One line is new in each:

```hcl
locals {
  module_ref = "6377b585b18405b632073899bdedde424a66c958" # v0.2.0
}
```

Every module source becomes
`git::https://github.com/greeterhq/greeter-infra-modules.git//modules/<name>?ref=${local.module_ref}`.
The service root has four such sources, the shared root five. The service root
puts the block above its first module block, and the shared root, which has no
`locals` block yet, after its header comment, with the same shape. No other line of
either root changes, and neither `.terraform.lock.hcl` changes (the locked providers
are unaffected; modules are not in the lock file).

A commit SHA pin stays a commit SHA pin: the tag is only a comment next to the
value, and the spec checks the 40-character value, not the comment.

Terraform 1.17 accepts a local in a module source. The user tested both roots with
Terraform 1.17.3, tflint and Checkov. Task 5.1 runs `bin/tf-check`, which checks
it again here.

**Infracost is not tested with it.** `cost.yml` has Infracost read the HCL of the
base and the head, not a plan. If it cannot resolve a local in a module source, the
pull request comment may be wrong, or the job may fail with an error about a module
source (the runbook, "Cost on pull request", already names that error). The cost
job is not a required check. The fallback is literal refs in all nine sources plus
the same test, changed to compare each source with the literal: the user decides
after reading the Infracost comment. This design records the fallback and does not
build it.

### D2. The expected plan, and what the comment shows

Each environment: `0 to add, 1 to change, 0 to destroy`. The one change is an
update in place of `module.observability.aws_iam_role_policy.canary`, attribute
`policy` (the bucket ARN is built from the bucket name, so the policy is known at
plan time). Nothing else in the service root changes: the variables and outputs of
all four modules are unchanged.

The output `root_ref` is a different matter. `plan.yml` plans the pull request with
the `root_ref` that the environment's state holds, so the plan comment of the pull
request shows the one resource change and no output change. `apply.yml` plans with
`root_ref` set to the merge commit, so the plan that is applied also changes the
output `root_ref`. Outputs are not part of the plan digest (which covers the
`<address>\t<action>` pairs of resource changes), so the digest check is not
affected.

The shared root shows no changes: `git diff v0.1.0 v0.2.0 -- modules/github-oidc-role`
is empty, so a new `ref` changes no resource. The user checks this by planning the
shared root after the merge (the shared root is not planned or applied by any
workflow).

### D3. The plan policy

`policy/plan/iam.rego`:

```rego
allowlist := {
	"xray:puttracesegments",
	"xray:putspans",
	"xray:putspansforindexing",
	"s3:listallmybuckets",
}

# permitted(statement, action): may this action stand on Resource "*" and on a
# broad Resource in this statement?
permitted(_, action) if lower(action) in allowlist

permitted(statement, action) if {
	lower(action) == "cloudwatch:putmetricdata"
	namespace_limited(statement)
}

namespace_limited(statement) if {
	condition := object.get(statement, "Condition", null)
	is_object(condition)
	equals := object.get(condition, "StringEquals", null)
	is_object(equals)
	valid_namespaces(object.get(equals, "cloudwatch:namespace", null))
}

valid_namespaces(value) if {
	is_string(value)
	value != ""
}

valid_namespaces(value) if {
	is_array(value)
	count(value) > 0
	every member in value {
		is_string(member)
		member != ""
	}
}
```

`iam-wildcard-resource` and `iam-broad-resource` each replace
`not lower(action) in allowlist` with `not permitted(pair.statement, action)`. This
is a sketch of the behavior; the code is written in task 2.

- **Only `StringEquals` counts.** `StringLike`, `StringEqualsIgnoreCase`,
  `StringEqualsIfExists` and any other operator do not, and neither does another
  condition key under `StringEquals`. Extra keys or operators next to the right one
  do not matter, because they can only narrow the statement further.
- **The key is matched exactly, in lower case.** IAM reads condition keys without
  regard to case, and the module writes `cloudwatch:namespace`. A key in another
  case is denied, which fails closed.
- **A missing or malformed `Condition` is denied, not an error.** `object.get` on a
  missing key gives `null`, and `is_object` guards each step, so a `Condition` that is
  a string, a list, a number or `null` leaves `namespace_limited` undefined and the
  action is not permitted. `plan.statements` already drops statements that are not
  objects.
- **The namespace is not fixed.** Any non-empty string, or a non-empty list of
  non-empty strings, passes. The module repository owns the value and its own test
  checks it. A fix-forward module version (D5) therefore passes the rule even if the
  namespace changes.
- **The action is matched without regard to letter case**, as the allowlist is, so
  `CLOUDWATCH:putmetricdata` needs the condition too.
- **A statement is judged as a whole.** The condition applies to every action of the
  statement, as in IAM. `["s3:ListAllMyBuckets", "cloudwatch:PutMetricData"]`
  with the condition passes, and without it the statement is denied for
  `PutMetricData`. A statement with `PutMetricData` and an action off the allowlist is
  denied as before.
- **`iam-broad-resource` uses the same helper.** `PutMetricData` on `arn:*` with the
  condition gives no broad denial, and without it gives exactly one
  `iam-broad-resource` message.
- Rule ids, the message format (`<rule-id>: <address>`, no value) and the count of
  ten rules do not change. A message never holds the condition or the namespace.

The v0.2.0 canary policy passes: its `PutMetricData` statement is alone, on `"*"`,
with the exact condition, and `s3:ListAllMyBuckets` stays on the allowlist.

### D4. Order and timing, read from the workflows

- **The pull request plan** (`plan.yml`) checks the plan with the policies of the base
  checkout (`github.event.pull_request.base.sha`, step "Check the plan against the
  policies", `--policy ${GITHUB_WORKSPACE}/policy/plan`). With the ruleset's strict
  policy, the base is the tip of `main` before the merge. So this pull request is
  judged by the old rule. The old rule allows both the old and the new canary policy.
- **Apply on merge** (`apply.yml`) takes `bin/` and `policy/` from
  `github.event.before`, the commit before the merge, and the service root from the
  merge commit. It is judged by the old rule too. The new rule applies from the next
  pull request and the next merge.
- **Drift** (`drift.yml`) reads `policy/plan` from the main checkout, and the root of
  the `root_ref` that the environment's state holds. `root_ref` changes when
  an apply on merge or a release deploy succeeds for that environment, and a release
  tag cut before this merge does not hold the new root. After the merge and before the
  apply, the drift plan is of the old root: the live canary policy equals the v0.1.0
  one, so the plan is empty, but the policy check reads every checked resource, no-op
  included, and the new rule on `main` denies the unconditioned `PutMetricData`:
  `iam-wildcard-resource: module.observability.aws_iam_role_policy.canary`. So the drift
  run fails for an environment from the merge until that environment is applied. Prod
  is applied last, after the reviewer's approval, so a drift run (the nightly at
  02:41 UTC, or a manual one) fails until then. The user approves prod soon after
  stage succeeds, and checks the stage canary first (security review, S1).
- **Other pull requests** that are open at the merge are planned with the new root
  after they are brought up to date, and they show the canary update until both
  environments are applied (the runbook already says to let an earlier apply finish).

### D5. Rollback

A plain revert of this change is stopped. Its pull request plan has the v0.1.0 canary
policy: the live policy (v0.2.0) is updated back to an unconditioned
`PutMetricData` on `"*"`. `plan.yml` judges it with the policies of `main`, which now
hold the new rule, so each plan job fails with
`policy: iam-wildcard-resource: module.observability.aws_iam_role_policy.canary`, and
the ruleset requires both plan jobs. Putting the old rule back in the same pull
request does not help, because the policies come from the base commit. Apply on merge
would fail the same way (policies from `github.event.before`), but it never starts
because the merge cannot happen.

A rollback therefore needs two pull requests, in this order:

1. The policy: restore the previous `policy/plan/iam.rego`, `iam_test.rego`,
   `spec/policy/plan_policy_spec.rb`, the two plan-policies requirements of this change
   and the runbook's two rule entries, so that the specs and the runbook describe the
   rule in force. It changes only `policy/`, `spec/`, `openspec/` and the runbook, which
   are not in the relevant paths of `plan.yml` (`infra/terraform/greeter-http/`,
   `bin/tf-plan-check`, `bin/package-lambda`, `.github/workflows/plan.yml`,
   `docs/slos.yaml`), so both plan jobs pass without a plan, `conftest verify` in the
   `Terraform` job tests the restored policies, and `apply.yml` does not start.
2. The module version: `module_ref` back to `2ea83eaebbbd528d61875803761bb2b8db5983e8` in
   both roots, with the remaining specs, tests and docs of this change reverted. Its plan is judged by
   the restored rule and passes, and apply on merge applies it (stage, then prod).

Until the first pull request has merged, a drift run on a rolled-back environment
cannot happen, because nothing is rolled back yet. **Fixing forward is preferred**: a
new module version that fixes the namespace passes the new rule as it stands (D3), in
one pull request. The runbook states both (task 4.1).

### D6. A release tag cut before this merge

`cd.yml` takes its tools from `main` and the Terraform root from the release commit
(`release/`), and plans it in release mode (`bin/tf-plan-check --release`). It has no
policy check, so the new rule does not matter. A tag cut before this merge
(`v0.5.35` or older) has the v0.1.0 root. Once an environment has applied this change,
that root plans an update of `module.observability.aws_iam_role_policy.canary` back to
the v0.1.0 policy. Release mode passes only the function's code update and the table's
deletion protection, and fails any other update with a line that ends
`apply from main first (runbook)`. So `deploy-stage` fails at its gate, nothing is
applied, and prod is never reached. The same holds for `restore-stage` when an apply
on merge runs while a release is in its gate, k6 or ZAP jobs (the plan of the failed
release's older root fails its gate and stage stays on the failed release).

The runbook's "Releases" paragraph already covers this: "A tag cut before any other
infrastructure merge (an alarm, SNS, logs) still fails the gate with `apply from main
first (runbook)`, and has the same way out" (a new tag cut from a commit that holds the
merge), and the `restore-stage` sentence follows. It names default tags and function
settings as examples; a canary role policy is an "other infrastructure merge". No
runbook change is needed for it, and tasks.md adds none. The next release has to be cut
from a commit that holds this merge, and after both environments are applied: a release
cut before the prod apply fails the prod gate with the same line.

### D7. Docs

- `.kiro/steering/terraform.md`, line 10: the `?ref=${local.module_ref}` form, where
  `module_ref` in the root's `locals` is the commit of v0.2.0, and how to read the
  modules at that tag
  (`git -C ../greeter-infra-modules show v0.2.0:modules/<name>/variables.tf`).
- `infra/terraform/shared/policies/README.md`, line 5: `greeter-infra-modules v0.2.0`.
- `docs/runbooks/adopt-terraform.md`, section "Policy on pull request", "How to fix each
  rule": the module inputs are read at v0.2.0, only after the reader checks that they
  are unchanged (`git -C ../greeter-infra-modules diff v0.1.0 v0.2.0 -- modules` shows no
  `variables.tf` change, as read for this design). The entry for `iam-wildcard-resource`
  and the entry for `iam-broad-resource` each say that `cloudwatch:PutMetricData` is not
  on the allowlist and needs `Condition` `StringEquals` `cloudwatch:namespace` with a
  non-empty value. Two paragraphs follow the list: the rollback of D5, and how to move to
  a later module version (change the one `module_ref` line in each of the two roots, take
  the commit with `git -C ../greeter-infra-modules rev-parse <tag>^{commit}`, and read the
  diff of the modules between the two tags first). The paragraphs name no rule id, because
  `spec/docs/policy_on_pull_request_runbook_spec.rb` looks for each id in one entry of its
  own, and they hold no `@` and no run of twelve digits.
- `docs/runbooks/adopt-terraform.md`, section "Apply a change to the CD policies": the two
  sentences about the move to v0.2.0 become history. The move, this change, needed the
  permission of `canary-role-policy-permission`, which was applied first. The general rule
  stays: a Terraform change that needs a new CD permission must not merge before the
  policy apply has succeeded.
- Not changed: `docs/adr/0004-terraform-replaces-sam.md` (it records the decision at its
  time), the inventories, the archive.
- Three Terraform test files name v0.1.0 in a comment; the version goes
  (`each-slo-input-is-derived-from-docs-slos-yaml`, `backstop-alarms-stay-in-place` and
  `each-slo-input-equals-the-module-default`). Their assertions do not change.

### D8. The spec deltas

All MODIFIED, each requirement copied in full with every scenario and every scenario
name unchanged (`openspec archive` refuses a renamed scenario). Names that now read
wrong stay: "Modules are pinned to the v0.1.0 commit", "All three roles use the pinned
module" (five roles) and "The allowlist holds exactly five actions" (four plus one
conditioned). The requirement texts stay at 500 characters or fewer, line breaks read
as spaces:

| Requirement | Characters |
|---|---|
| terraform-stack, "The Terraform root composes the four modules for one environment" | 497 |
| shared-iam-roles, "The shared root adopts the GitHub OIDC roles by import" | 496 |
| plan-policies, "Plan policies in policy/plan deny unsafe table, key, log group and IAM settings" | 496 |
| plan-policies, "A broad Resource is denied for an action off the allowlist" | 499 |
| slo-definitions, "The root's SLO alarm inputs match docs/slos.yaml" | 433 |

To stay under the limit, the shared requirement says "the v0.2.0 commit, set once as the
local `module_ref`" and leaves the 40-character commit to its scenario "All three roles
use the pinned module", and the policy requirement drops the word "fixed" and shortens
"unit test file". The service root's requirement keeps the commit. The scenario "Only an
action off the allowlist makes a broad Resource a denial" had "each of the five
allowlisted actions in one list" on Resource `arn:*` with no failure; that is false for an
unconditioned `PutMetricData` under the new rule, so the delta changes that scenario's
text (its name stays). No other requirement contradicts this design.

## Security review

Following `.kiro/steering/security-review.md`, before any change. The change touches IAM
policy checks and Terraform pins, not a handler.

| Item | Finding | Status |
|---|---|---|
| OWASP API Top 10 for this handler | No handler, route, status code or header changes. | Not applicable |
| Input reflection, error leakage, log injection | The policy messages stay `<rule-id>: <address>`. They hold neither the condition nor the namespace (spec scenario). | No finding |
| IAM scope | Narrows. After the apply the canary role may publish metrics only to `CloudWatchSynthetics`. See S1. | S1 |
| Dependency confusion on greeter-core | greeter-core and the Gemfile do not change. The modules come from a git source pinned to a commit SHA. The commit equals the tag (`rev-parse v0.2.0^{commit}`), and `git diff v0.1.0 v0.2.0 -- modules` was read: two files. The tag stays a comment only. | No finding |
| New traffic to a deployed stage | None. The user's check reads CloudWatch and the canary's own runs. | Not applicable |
| Tokens and secrets | None. No email address, secret or token is added to any file. | No finding |
| Telemetry | No guest name anywhere. The metric is `SuccessPercent`. | No finding |
| Third-party actions, event payloads | No workflow changes. | Not applicable |
| The new rule does not judge its own pull request | D4. The v0.2.0 policy is tested against the new rule in the spec (scenario "The policies of the pinned modules pass") and in `iam_test.rego`. | S2 |
| Rule gap: namespace not fixed, key matched in lower case | D3. A module version can name any namespace; the module's tests own the value. | S3 |

### S1. The canary may lose its metrics

The risk: the canary publishes to another namespace than `CloudWatchSynthetics`, the
call is denied, no `SuccessPercent` arrives, and `CanarySuccessAlarm` goes to ALARM
(it treats missing data as breaching, period 300, one evaluation period). The module's own test
asserts the policy, and the alarm reads the same namespace; the apply shows whether it holds. The paging topic has no
subscription (`alarm_email` is `""`), so nothing pages: the user has to look. After each
apply, stage first and prod after the approval, the canary runs every 5 minutes
(`canary_schedule`), so wait for two runs and check:

1. The canary's next runs pass (Synthetics console, or `aws synthetics get-canary-runs`
   for the `canary_name` of the environment's tfvars file).
2. New `SuccessPercent` data arrives: namespace `CloudWatchSynthetics`, dimension
   `CanaryName` equal to `canary_name`, data points after the apply time.
3. `CanarySuccessAlarm` (name in the tfvars file) is not in ALARM.

Check stage before approving prod. If a check fails, fix forward (D5); do not approve
prod. A failed check in prod after the apply is fixed forward too.

### S2. This pull request is judged by the old rule

Accepted, with the mitigations of D4. The new rule is tried against the v0.2.0 policy by
the spec and the rego tests before the merge.

### S3. What the rule does not check

The rule checks the shape of the condition, not the namespace. A later module version
could publish to any namespace and pass. The module repository's test fixes it, and a
change of namespace reaches the pull request plan as a one-line diff of the canary policy
to read. The condition key in another letter case is denied (fails closed).

## Test plan

Tests are written first, and shown red for the right reason (an expectation failure, not
a `NameError` or a syntax error). Writing under `spec/`, `policy/plan/*_test.rego` and
`infra/terraform/*/tests/` needs the user to open the test guard first.

### `spec/infra/terraform_root_spec.rb` and `spec/infra/terraform_shared_root_spec.rb`

- A spec-local method (like `default_tags_problems`) reads the text of the root's `.tf`
  files and returns the problems: a module block whose source is not exactly
  `<url>/<name>?ref=${local.module_ref}` (a literal `?ref=` in one source, another `ref`
  or another local fails), a block count or a module name set that differs (four for the
  service root, five for the shared root), the number of assignments of `module_ref` not
  being exactly one, an assignment outside a `locals` block, and a value that is not the
  string literal `6377b585b18405b632073899bdedde424a66c958`. A trailing comment such as
  `# v0.2.0` is allowed. Comment lines are removed first, so a comment never counts as the
  literal and never counts as a second `module_ref`.
- The tagged example of each file runs it on the real files:
  `module_sha` becomes the v0.2.0 commit, and the sources are compared with
  `?ref=${local.module_ref}`.
- Untagged failure examples on copies of the text, each expecting exactly the one
  problem it causes: a comment `# module_ref = "<commit>"` and no assignment; a second
  `module_ref` in another `locals` block; a literal `?ref=<commit>` in one source;
  `module_ref` in another place than `locals`; an old commit as the value; a short value
  and an upper-case value; a value from a variable; a fifth module block (service root)
  or a sixth (shared root); and one example that the expected text, with a trailing
  `# v0.2.0` and a comment that holds `module_ref`, has no problem.

### `policy/plan/iam_test.rego` and `spec/policy/plan_policy_spec.rb`

- Each of the four allowlisted actions passes on `"*"`, and each of five other actions is
  denied (`xray:PutTelemetryRecords`, `s3:ListBucket`, `cloudwatch:PutMetricAlarm`, `logs:*`,
  `kms:*`), on all five carriers.
- `cloudwatch:PutMetricData` on `"*"`: the passing values of the new scenario (a string, a
  list of strings, a string with extra keys, another operator next to it, other letter case
  of the action, the action in a list with `s3:ListAllMyBuckets`), and, as denials with
  exactly one `iam-wildcard-resource` message, no `Condition`, `""`, `[]`, `["Custom/App", ""]`,
  `["Custom/App", 5]`, `5`, `StringLike`, `StringEqualsIgnoreCase`, another key under
  `StringEquals`, and a `Condition` that is a string, a list or `null`, on all five carriers.
- The same rule for a broad Resource (`arn:*`): the conditioned action passes, the
  unconditioned one and the four malformed values give exactly one `iam-broad-resource`
  message, and `["*", "arn:*"]` with `s3:GetObject` still gives both messages.
- The canary statements of v0.2.0 replace those of v0.1.0 in "The policies of the pinned
  modules pass".
- Every existing scenario keeps its tagged example (`requirement:` and `scenario:` slugs
  unchanged). The new scenario "PutMetricData on Resource star needs a namespace
  condition" gets one tagged example,
  `scenario: 'putmetricdata-on-resource-star-needs-a-namespace-condition'` with the
  requirement slug of "Plan policies in policy/plan deny unsafe table, key, log group and
  IAM settings". `spec/support/policy_plan.rb` does not change: the conditions are added
  in the spec with `merge('Condition' => ...)`.

### Scenario to example map (the trace check)

| Scenario | Tagged example | Change |
|---|---|---|
| terraform-stack, Modules are pinned to the v0.1.0 commit | `terraform_root_spec.rb`, "composes exactly the four modules ..." | rewritten, same tags |
| shared-iam-roles, All three roles use the pinned module | `terraform_shared_root_spec.rb`, "composes the five roles ..." and "locks only the aws provider ..." (two examples share the slug today) | first rewritten, second unchanged |
| plan-policies, The allowlist holds exactly five actions | `plan_policy_spec.rb`, "holds exactly five allowlisted actions" | rewritten, same tags |
| plan-policies, PutMetricData on Resource star needs a namespace condition | `plan_policy_spec.rb`, new | new example |
| plan-policies, Only an action off the allowlist makes a broad Resource a denial | `plan_policy_spec.rb`, "denies a broad Resource only for an action off the allowlist" | rewritten, same tags |
| plan-policies, The policies of the pinned modules pass | `plan_policy_spec.rb`, "passes the function policy and the canary policy ..." | v0.2.0 statements, same tags |
| every other scenario of the five requirements | its existing tagged example | unchanged |

`spec/trace_check_spec.rb` does not flag a scenario that has no tagged example. It fails
only for a requirement with no tagged test and for a tag that matches no requirement or
scenario. So the new scenario's example is checked by review and by task 1.4.
The rego tests carry no tag; each names the scenario it covers in a comment.

### Which tests fail before the implementation, and which pass

Before task 2 and 3 (the old rule, v0.1.0 sources):

| Test | Result | Reason |
|---|---|---|
| New rego tests: `PutMetricData` without a valid condition denied (wildcard) | fail | the old allowlist holds it, so `deny` is the empty set instead of one message |
| New rego tests: letter case, action in a list, malformed `Condition`, broad Resource without a valid condition | fail | same: no denial |
| Rego tests: four actions pass, five others denied, both messages for `["*", "arn:*"]` with `s3:GetObject`, conditioned `PutMetricData` passes, v0.2.0 canary statements pass | pass | the old rule passes all of them |
| `plan_policy_spec.rb`: "The allowlist holds exactly five actions" | fail | the unconditioned `PutMetricData` run exits 0, expected 1 |
| `plan_policy_spec.rb`: the new scenario | fail | the denial runs exit 0 |
| `plan_policy_spec.rb`: "Only an action off the allowlist ..." | fail | no `iam-broad-resource` for the unconditioned `PutMetricData` |
| `plan_policy_spec.rb`: "Every policy has a unit test file" | fail | `conftest verify` runs the red rego tests and exits 1 |
| `plan_policy_spec.rb`: "The policies of the pinned modules pass", and all other examples | pass | the old rule ignores conditions |
| `terraform_root_spec.rb` and `terraform_shared_root_spec.rb`: the rewritten tagged examples | fail | no `module_ref`, and the sources hold the v0.1.0 commit |
| The untagged failure examples of both files | pass | they test the spec's own method on text copies |
| Other examples of both files, including the lock file ones | pass | nothing else changes |
| The three Terraform test files | pass | comment-only edits |

`bin/tf-check` fails at `conftest verify` until task 2 is done.

## Risks / Trade-offs

- [The canary loses metrics] S1. Checked after each apply; stage before prod.
- [Drift fails until prod is applied] D4. Accepted; the approval of prod follows the stage
  canary check.
- [A plain revert is blocked] D5. Two pull requests, or fix forward.
- [Infracost cannot read the local] D1. Not required; the fallback is recorded.
- [An old release tag fails its gate] D6. Fails safe, nothing applied, same way out as other
  infrastructure merges.
- [The shared requirement text does not hold the commit] Its scenario does. Accepted, to
  meet the 500-character limit (D8).

## Migration Plan

The order for the user is in tasks.md ("After the merge"). In short: update
`.talismanrc`, commit, read the two plan comments and the Infracost comment, merge, let
stage apply, check the stage canary, approve prod, check the prod canary, run the drift
workflow, plan the shared root (no changes expected). Rollback: D5.

### Files that need the user

`.talismanrc` has a checksum entry for twelve of the files this change edits
(`infra/terraform/greeter-http/main.tf`, `infra/terraform/shared/main.tf`, the three
Terraform test files, `policy/plan/iam_test.rego`, the three spec files, the runbook,
`.kiro/steering/terraform.md` and `infra/terraform/shared/policies/README.md`), and one
per file of the earlier changes under `openspec/`. The new commit SHA appears in several of
them and in this change's own files. The user updates `.talismanrc` before the commit; the
agent does not edit it.

## Decided questions

1. `module_ref` goes in its own `locals` block in each root.
2. The sentences about v0.2.0 in "Apply a change to the CD policies" are reworded as
   history (D7, task 4.4).
3. The commit stays only in the scenario of the shared-iam-roles requirement, because of
   the 500-character limit. The "Releases" paragraph does not change (D6).
