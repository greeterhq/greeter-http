# Proposal

## Why

Wave 2 Card 7, change 3b of the SAM removal, after retire-template-requirements
(3a, archived in #104). Stage and prod are managed by
`infra/terraform/greeter-http`, CD deploys with `terraform apply`, drift
detection is live and v0.5.34 is deployed. Nothing deploys with SAM, yet the
template, the roll-back script, the local env file, cfn-lint, the setup-sam pin
exception (issue #71), a perf script that asks CloudFormation for the function
(issue #66) and many SAM instructions are still in the repo. They describe a
deploy path that no longer exists, and nothing stops them from coming back.

## What Changes

- Deleted: `infra/template.yaml`, `infra/rollback.sh`, `env.json.example` and
  `spec/infra/template_retention_spec.rb`, the last test that reads the
  template.
- cfn-lint goes: the security job installs only checkov, pinned to the version
  the Terraform job uses, and `bin/security-scan` runs bundle-audit and checkov
  only.
- `bin/check-action-pins` loses `MAJOR_ONLY`, so every action needs an exact
  `vX.Y.Z` comment; the setup-sam fixture goes (issue #71).
- `perf/cloudwatch_init_duration.rb` takes the function name from a required
  argument or from `terraform output -raw function_name` of the service root,
  with no default stack name and no `aws cloudformation` call (issue #66).
- A new RSpec check fails when a tracked file outside the excluded paths
  mentions SAM tooling, and prints each file and line.
- Comment and doc edits only, no behaviour change: `README.md` and
  `docs/observability.md` no longer mention SAM (local development is
  `bundle exec rackup`); the comments in `cd.yml`, `ci.yml`, `slo-report.yml`,
  `.gitignore`, `lib/greeter_http/app.rb`, `lambda_function.rb`,
  `infra/terraform/shared/policies/README.md` and
  `spec/infra/terraform_imports_spec.rb` no longer name SAM tooling. The
  `.gitignore` entry `/.aws-sam/` goes, because nothing writes it.
- `docs/runbooks/adopt-terraform.md` gets "Remove SAM": merge, delete the
  repository variable `STAGE_STACK_NAME`, release v0.5.35, and check the version
  header of both APIs.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `stack-retention`: REMOVED "Every template resource is retained", its only
  requirement, so the capability is retired at archive.
- `dependency-scanning`: MODIFIED "CI fails on a known advisory" and "A failed
  advisory database update is reported" (no cfn-lint); REMOVED "Every action is
  pinned to a commit SHA" and ADDED "Every action is pinned to a commit SHA
  with no exceptions".
- `terraform-cutover`: ADDED "No tracked file mentions SAM tooling".

Six requirement deltas: 2 REMOVED, 2 MODIFIED, 2 ADDED.

## Non-goals

- Changing any infrastructure, the Terraform roots, a workflow's jobs or
  triggers (other than the cfn-lint install and its security-scan step), or
  any behaviour of the service.
- Removing `PROD_STACK_NAME` (design.md D6).
- Editing `docs/adr/`, `openspec/specs/` or the inventory files, which still name
  the template or CloudFormation as history; or `.talismanrc`, which the user
  maintains.
- Running any command that reaches AWS. The user's GitHub and release steps are
  in the runbook.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change). greeter-infra-modules is not read or changed.
- Deleted: `infra/template.yaml`, `infra/rollback.sh`, `env.json.example`,
  `spec/infra/template_retention_spec.rb`,
  `spec/fixtures/action_pins/major_only.yml`.
- Changed: `bin/check-action-pins`, `bin/security-scan`,
  `perf/cloudwatch_init_duration.rb`, `.github/workflows/ci.yml` (security job
  and comments), the comment-only files listed above, `README.md`,
  `docs/observability.md`, `docs/runbooks/adopt-terraform.md`, and the specs in
  tasks.md.
- GitHub settings the user changes: deletes the repository variable
  `STAGE_STACK_NAME`.
- AWS: nothing changes with this change. Release v0.5.35 carries 3a's root
  change; its plan must show only the function update.
- The user removes the stale `infra/template.yaml` and `env.json.example`
  entries from `.talismanrc` in the implementation commit (design.md D5).
