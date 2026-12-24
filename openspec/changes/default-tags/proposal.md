# Proposal

## Why

No resource of greeter-http carries a `Service` or `Environment` tag today. The
live resources have only the SAM tags `lambda:createdBy = SAM` and
`httpapi:createdBy = SAM`, and `aws:` tags that AWS manages. Cost and ownership
views by service and environment need both tags on every resource that can have
them.

The observability module has no `tags` input (greeter-infra-modules v0.1.0), so
its alarms, topic, bucket, role and canary cannot be tagged without a new module
version. The AWS provider's `default_tags` tags them, and every other taggable
resource, from one place.

The change `tag-permissions` (#124, 4ed12fd) is merged and applied. Both CD
roles may now write exactly the tag keys `Service` and `Environment` on their own
environment's resources, so the apply that adds the tags can run.

## What Changes

- `infra/terraform/greeter-http/providers.tf`: a local `default_tags` with
  exactly `Service = "greeter-http"` and `Environment = var.environment`, and a
  `default_tags` block with `tags = local.default_tags` in the one `aws`
  provider. `region` and `allowed_account_ids` stay. The comment "No
  default_tags: ..." is replaced by one that is true now.
- A new Terraform test,
  `infra/terraform/greeter-http/tests/the-default-tags-are-service-and-environment.tftest.hcl`,
  that checks the value of the local for both tfvars files.
- Text checks in `spec/infra/terraform_root_spec.rb` that the root has one `aws`
  provider with one `default_tags` block that uses the local, and that the shared
  root has none.
- `docs/runbooks/adopt-terraform.md`: tags join the cases an older release tag
  lacks, a short paragraph on adding or removing a tag key, the sentences
  that hold `default-tags` back are corrected, and step 3 of "Roll back prod"
  also names the `apply from main first (runbook)` lines.
- Merging starts `apply.yml`: stage, then prod after approval. Each plan is
  expected to change 21 resources in place and only their `tags_all`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `terraform-stack`:
  - MODIFIED "Every module input reproduces the live value": the scenario "Tags
    match the inventory" no longer says that no provider default tags are set.
  - ADDED "Every taggable resource carries the Service and Environment tags",
    with three scenarios.

## Non-goals

- A third tag key, a tag value that is not `greeter-http` or the environment, or
  removing a key. A new key needs the CD policies changed and applied first; a
  removal needs its own change (design.md D7).
- Default tags in `infra/terraform/shared` (design.md D2), or any change to
  modules, tfvars files or inventories.
- A new module version, or the `tags` input of the modules that have one.
- Changing `function_tags` or `api_tags`: the SAM tags stay.
- Tag-based access control, or a condition on tag values.
- Applying anything, committing, or running a command that reaches AWS. The user
  merges, approves prod and runs the drift check.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change).
- Changed: `infra/terraform/greeter-http/providers.tf`, the new Terraform test,
  `spec/infra/terraform_root_spec.rb`, `spec/infra/terraform_tests_spec.rb` and
  `docs/runbooks/adopt-terraform.md`.
- Merging changes a path of `.github/workflows/apply.yml`
  (`infra/terraform/greeter-http/**`), so the merge starts an apply of stage and,
  after the reviewer of `prod` approves, of prod.
- AWS, applied by `apply.yml`: the tags of 21 resources per environment. No
  resource is created or destroyed.
