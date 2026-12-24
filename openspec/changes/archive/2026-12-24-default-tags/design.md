# Design

## Context

See proposal.md for why. Facts this design depends on, with where each comes
from:

- **The permission is in place.** `tag-permissions` is merged (#124, 4ed12fd)
  and was applied to AWS by the user. `TagOwnResources`, `TagApiPatch` and
  `TagApi` in `cd-deploy-stage.json` and `cd-deploy-prod.json` allow the tag
  actions on the environment's 21 taggable resources (19 ARNs, the API and its
  `$default` stage) with `ForAllValues:StringEquals` on `aws:TagKeys` set to
  exactly `Service` and `Environment`. There is no untag action
  (`infra/terraform/shared/policies/README.md`).
- **The 21 resources.** The API and its stage, 2 log groups, 2 IAM roles, the
  function, the table, the KMS key, 9 alarms, the canary bucket, the topic and
  the canary. The other 12 of the 33 imported resources take no tags: 3 role
  policies, the 2 policy attachments, the integration, the route, the Lambda
  permission, the dashboard and 3 bucket configuration resources. Trial plans
  of both tfvars files with the real provider, all resources as creates and
  without AWS access, showed `tags_all` with both tags on exactly these 21.
- **The observability module has no tags input.** `lambda-http-api`, `kms-key`
  and `dynamodb-counter` have a `tags` input; `observability` has none
  (greeter-infra-modules v0.1.0). `default_tags` is the only way to tag its nine
  alarms, topic, bucket, canary and canary role without a new module version.
- **Live tags today.** `function_tags` is `lambda:createdBy = SAM` and
  `api_tags` is `httpapi:createdBy = SAM`. The inventories hold no tag with the
  key `Service` or `Environment` (the `Service` entries in them are alarm metric
  dimensions and IAM principals).
- **How a mock provider behaves.** A mock provider does not show
  `default_tags` in a Terraform test, so no test can read the tags of a planned
  resource. A test can read `local.default_tags`. In a trial, a test of that
  local passed for both tfvars files, failed when the value was wrong, and all
  existing Terraform tests still passed.
- **What apply.yml does with this change.** `providers.tf` is under
  `infra/terraform/greeter-http/**`, a path of `apply.yml`. The merge applies
  the merge commit's root to stage, then to prod after the `prod` reviewer
  approves; `apply-prod` needs `apply-stage`. Each job plans with the
  `release_tag` in the environment's state and gates the plan with
  `bin/tf-plan-check --pull-request`, which allows an update of any type and
  blocks only a stateful destroy or a turned-off protection. The plan must have
  the digest of the one plan comment on the pull request. The comment is the
  gate report (`plan-check: import N, add N, change N, destroy N`, one line per
  changed resource with its changed attributes, and the digest). It does not
  hold Terraform's own `Plan:` line.
- **What a release plan does with this change.** `bin/tf-plan-check --release`
  passes only an update of the function's code (and computed attributes) and
  the table's deletion protection. Any other update fails with
  `apply from main first (runbook)`; a function update of any other attribute
  fails with `settings change only through apply on merge (runbook)`.
- **Checks that read these files.** `spec/infra/terraform_root_spec.rb` reads
  the root's `.tf` files as text, and its example "runs every Terraform test of
  both roots under the mock provider with command = plan" requires every file
  in `tests/` to declare `mock_provider "aws"` and every `run` to set
  `command = plan`. `spec/infra/terraform_tests_spec.rb` traces each Terraform
  test file through one tagged example and runs only with
  `GREETER_TERRAFORM_TESTS=1`. Both comments in the two `providers.tf` files
  contain the word `default_tags`, so a text check must match a block, not the
  word.

## Goals / Non-Goals

**Goals:**
- Every taggable resource of greeter-http carries `Service = "greeter-http"` and
  `Environment = var.environment`, set once.
- The value is checked by a Terraform test and the use by an RSpec text check.
- The apply is reviewed before the merge and recoverable after a failure.

**Non-Goals:** see proposal.md.

## Decisions

**D1. The provider sets the tags.** In `infra/terraform/greeter-http/providers.tf`:

```hcl
locals {
  default_tags = {
    Service     = "greeter-http"
    Environment = var.environment
  }
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = local.default_tags
  }
}
```

`region` and `allowed_account_ids` stay. The comment "No default_tags: they would
add tags to every adopted resource and turn the import into a change" is
replaced by one that is true now: the root sets the two tags once, here, because
the observability module has no tags input; adopted resources get them in place
at the first apply after this change; and the CD roles may write exactly these
two keys. The local holds exactly two keys.

**D2. The shared root keeps no default tags.** `infra/terraform/shared` is not
changed, and neither are the modules, the tfvars files or the inventories. Its
comment ("No default_tags: they would add tags to the adopted roles ...") stays
true. The scenario "The shared root sets no default tags" makes that checked.

**D3. Two layers of test, because of the mock provider.** A new Terraform test,
`tests/the-default-tags-are-service-and-environment.tftest.hcl`, with mock
providers and `command = plan`, checks the local: exactly the keys `Service`
and `Environment`; `Service` is `greeter-http`; `Environment` equals
`var.environment` and `var.stack_name` is `greeter-http-<that value>`, so a value
copied from the other tfvars file fails; neither key is in `var.function_tags`
or `var.api_tags`. It needs the `override_resource` blocks of
`tags-match-the-inventory.tftest.hcl`, because every import target needs one
under the mock provider. An RSpec text check confirms that the provider uses the
local: one `provider "aws"` block, one `default_tags` block in it, and
`tags = local.default_tags`. Neither layer shows the tags on a real resource.
The plan comment on the pull request is the check against the real resources
(D4).

**D4. Merging starts apply.yml, so the plan comment is checked before the
merge.** The user reads the plan comment of the pull request for each
environment. The comment must show `plan-check: import 0, add 0, change 21,
destroy 0`, 21 lines of the form `<address>: update tags_all`, and nothing else
in those lines except, on the function, attributes marked
`(known after apply)` that the provider computes, if any. A create, a delete, a
replace, a changed attribute other than `tags_all`, or a count other than 21 is
not this change: do not merge. This is an expectation the comment must confirm.
The trial plans showed every resource as a create, so they did not show
updates; only the comment of the pull request, planned against the real state,
is the evidence for 21 updates and `tags_all` alone. Terraform's own
`Plan: 0 to add, 21 to change, 0 to destroy` line is not in the comment
(`plan.yml` puts the gate report and the policy lines there), so the numbers to
read are the `plan-check:` counts.

After the merge: approve prod only after the stage apply has succeeded. Then run
`drift.yml` by hand (it has `workflow_dispatch`) and check that both
environments show no change.

**D5. Eight services are tested only by the stage apply.** The `aws:TagKeys`
condition was tested in AWS only for API Gateway and S3 (tag-permissions design
Risks). For Lambda, IAM, KMS, DynamoDB, Logs, SNS, CloudWatch and Synthetics the
stage apply is the test. If one fails with `AccessDenied`, stage can be partly
tagged, prod is not touched because `apply-prod` needs `apply-stage`, and
nothing is created or destroyed. Recovery is the runbook section "Apply on
merge", "Recovery": find the denied action in CloudTrail, fix the CD policies in
their own pull request and apply the shared root ("Apply a change to the CD
policies"), then open a new pull request that touches the Terraform; its plan,
made from the real state, holds the tags that did not apply, and it applies to
stage and then to prod. A re-run applies nothing.

**D6. A release tag cut before this merge cannot deploy.** A release tag cut
before this merge (`v0.5.35` is the newest tag and `lib/greeter_http/version.rb`
is `0.5.35`, so every existing tag) has a root without the tags. Once the tags
are in state, its CD plan removes them from the 21 resources. The release gate
(`bin/tf-plan-check --release`) fails the 20 resources that are not the function
with `apply from main first (runbook)` and the function with
`settings change only through apply on merge (runbook)`, in `deploy-stage`,
and nothing is applied. The next release tag must be on a commit that holds this
change. From the runbook text:

- **restore-stage** (`cd.yml`) plans the failed release's root, with the good
  release's zip. If the failed release is one that was cut before this merge and
  was in its gate, k6 or ZAP jobs when the merge applied, its root lacks the
  tags, the restore plan fails the same gate, nothing is applied, and stage
  stays on the failed release with the run red. The runbook paragraph "Releases"
  already describes this race for function settings; the tag case is the same.
- **Roll back prod** applies the last good zip with the root at the failed
  release's commit. For a `<failed>` tag cut before this merge, step 3's gate
  fails for the same reason, and the way out the runbook gives is the one to use:
  replace the root with the newest `main` commit whose `apply.yml` run applied to
  prod, which holds the tags after this merge. The runbook step names only the
  line that ends `settings change only through apply on merge (runbook)` and a
  missing function setting. The tag case also prints `apply from main first
  (runbook)` lines. The existing step already ends in the right action, so
  task 3.3 only adds those lines to it as a second sign of the same cause.

**D7. A third tag key, or removing one, needs its own change.** Each CD role may
write exactly the keys `Service` and `Environment` and has no untag action.
Adding a third key to `local.default_tags` needs the CD policies changed and
applied first, or the apply fails with `AccessDenied`. Removing a key fails at
the apply, because untagging needs a permission neither role has; it needs its
own change that decides who removes the tag. Because of this, reverting this
change on `main` does not roll the tags back through CD: the revert's plan
removes them and fails at the stage apply. The tags stay, and the fix goes
forward.

## Risks

- **Eight services untested** (D5). Accepted: the failure is closed and
  recoverable, and the stage apply is the test.
- **No CD rollback** (D7). The tags are low risk to leave in place.
- **The trial is not the pull request plan.** The trial showed creates, so the
  "21 updates, `tags_all` only" expectation is not yet observed. The plan comment
  is checked before the merge (D4).
- **Precedence on a shared key.** The AWS provider gives a resource's own `tags`
  precedence over `default_tags` for the same key. The scenario "The default tags
  are Service and Environment" keeps the two keys out of `function_tags` and
  `api_tags`, so there is no shared key.

## Security review

**S1. Tags are readable by anyone with read access.**
- Risk: tag keys and values show in the console, the plan and state, cost
  reports, and to every role that reads tags (including the drift and plan
  roles and anyone with `tag:GetResources`). A secret or personal data in a tag
  would be exposed.
- Control: the two values are the literal `greeter-http` and `var.environment`,
  which a validation limits to `stage` or `prod`. No input, secret, name or
  email reaches a tag, and the local has exactly two keys.
- Test: the Terraform test of scenario "The default tags are Service and
  Environment" fails on a third key or another value.

**S2. Overwriting an existing tag.**
- Risk: the provider writes `Service` and `Environment` over a live tag with
  the same key and a different value.
- Control: the inventories hold no tag with either key; the live non-`aws:` tags
  are `lambda:createdBy = SAM` and `httpapi:createdBy = SAM`. `function_tags`
  and `api_tags` hold neither key. A CD role can still overwrite the value later
  (tag-permissions S5): accepted there, because no policy here grants access by
  tag, and a drift plan shows the difference.
- Test: the Terraform test of the same scenario (neither key in `function_tags`
  or `api_tags`), and the existing "Tags match the inventory" test, which keeps
  the SAM tags. The plan comment of D4 shows only `tags_all` changing.

**S3. Access control based on tags.**
- Risk: a policy that allows or denies by `aws:ResourceTag/Service` or
  `aws:ResourceTag/Environment` would start to match these resources, and a
  service control policy, permission boundary or another repository's policy
  could change who can reach them.
- Control: `git grep` of this repository (excluding `.git`, `tmp/`, `vendor/`
  and archived changes) for `aws:ResourceTag`, `aws:RequestTag`,
  `aws:PrincipalTag`, `ResourceTag/` and `PrincipalTag/` finds nothing; the only
  `aws:TagKeys` uses are the limiting conditions of the three CD tag statements
  and their checks. Policies outside this repository (account SCPs, permission
  boundaries, greeter-infra-modules, other repositories) were not checked from
  here.
- Test: none can prove it from this repository. Accepted, with one step for
  the user before the merge: confirm that no SCP, boundary or other policy in
  the account uses these two keys as a condition.

**S4. A partial apply on stage.**
- Risk: the first apply of tags on one of the eight untested services fails with
  `AccessDenied`, and stage ends with some resources tagged and some not.
- Control: `apply-prod` needs `apply-stage`, so prod is not touched. The plan
  has no create or destroy, so a partial apply leaves no resource missing. The
  next merge plans from real state (D5). Stage and prod differ until then, and
  the nightly drift run reports the stage difference.
- Test: none possible without AWS. The stage apply is the test. Accepted.

**S5. An older release tag that would remove the tags.**
- Risk: a release tag cut before this merge has a root without the tags, and its
  CD plan would remove them.
- Control: the release gate fails that plan before any apply (D6), so nothing is
  applied and no tag is removed. Removal is also impossible for the CD roles,
  which have no untag action.
- Test: no new test. The existing example "fails a change the CD role cannot
  apply, naming each resource with the hint" in
  `spec/bin/tf_plan_check_release_spec.rb` covers an update of a non-function
  resource, and "fails a function setting change, naming the setting and not the
  code attributes" in `spec/bin/tf_plan_check_release_function_spec.rb` covers
  the function. Neither uses `tags_all` itself, so the tag case rests on the
  gate's general rule. The runbook change (task 3) tells the reader which tag to
  cut.

**S6. A wrong Environment value on prod.**
- Risk: `Environment` is `stage` on a prod resource or the reverse. The CD
  policies limit tag keys, not values, so AWS would accept it.
- Control: `var.environment` has a validation (`stage` or `prod`), `stack_name`
  must be `greeter-http-<environment>`, and the local takes its value from
  `var.environment` only, never a literal. The provider uses the local (D3).
- Test: the Terraform test runs for both tfvars files and requires
  `Environment == var.environment` and `stack_name == "greeter-http-<Environment>"`;
  the RSpec check requires `tags = local.default_tags` and fails a hard-coded
  map. The plan comment (D4) is reviewed per environment before the merge.
