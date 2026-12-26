# Proposal

## Why

Card 8 left three small follow-ups.

A. `vendor/greeter-core-api.md` says `greeter-core 0.1.2` in its title and in its
first paragraph. `Gemfile.lock` resolves `greeter-core (0.1.3)` (issue #67). The
library code of the two gems differs only in `Greeter::Core::VERSION`, so the
API the file describes is still right. The file also does not document
`Greeter::Core::VERSION`, which `greeter-http` sends in `X-Greeter-Core-Version`
(`lib/greeter_http/adapters/version_headers.rb`). Nothing checks the file against
the lockfile, so the same drift will happen again.

B. The summary of the plan gate in `cd.yml` (step "Gate the plan (release mode)"
in `deploy-stage`, `restore-stage` and `deploy-prod`) and the exit code 2 branch
of the step "Plan for drift" in `drift.yml` write a fixed fence of three
backticks. A `for_each` key such as `module.api.aws_cloudwatch_log_group.this["a```b"]`
closes that fence early and the rest of the text becomes Markdown in the job
summary. `drift.yml` already has a `fence_for` function, in the step "Check the
drift plan against the policies", that picks a fence longer than any backtick
run in the text.

C. `docs/runbooks/adopt-terraform.md`, section "Policy on pull request", ends the
advice for `policy: error` with "because conftest did not run on the runner".
`plan.yml` writes `policy: error` in more cases than that.

## What Changes

- `vendor/greeter-core-api.md`: both mentions of `0.1.2` become `0.1.3`, and a
  short entry for `Greeter::Core::VERSION` is added. All other text stays.
- `.github/workflows/cd.yml`: in the three steps "Gate the plan (release mode)",
  define `fence_for`, write the gate's stdout with `tee` to a file under
  `$GITHUB_WORKSPACE/tmp`, then write the heading, the fence, the file and the
  closing fence to the summary, also when the gate fails, and exit with the
  gate's code.
- `.github/workflows/drift.yml`: in the exit code 2 branch of "Plan for drift",
  define `fence_for`, write the addresses and the `Plan:` line to their own file
  under `tmp/`, then fence that file. `planned=true`, the exit codes, the log and
  all other summary texts stay as they are.
- `docs/runbooks/adopt-terraform.md`: the end of the `policy: error` sentence
  says the check could not run or left no valid result. The advice to re-run once
  and then tell the maintainer stays.
- Tests (written in the red group, with the test guard open):
  `spec/docs/greeter_core_api_spec.rb` and a check in
  `spec/support/greeter_core_api_check.rb`; the S3 example and new examples in
  `spec/workflows/cd_terraform_deploy_spec.rb`; new examples in
  `spec/workflows/drift_workflow_spec.rb`; one example in
  `spec/docs/policy_on_pull_request_runbook_spec.rb`; the comment at the top of
  `spec/contracts/core_ports_spec.rb` names no version.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `dependency-scanning`: ADDED "The greeter-core API description names the locked version", 3 scenarios.
- `terraform-deploy`: ADDED "The plan gate summary fence is longer than any backtick run", 3 scenarios.
- `drift-detection`: ADDED "The drift summary fence is longer than any backtick run", 2 scenarios.
- `plan-on-pull-request`: MODIFIED "The runbook explains a policy denial", every
  existing scenario unchanged, 1 scenario added.

## Non-goals

- Any change in AWS. No file that starts `apply.yml` is touched, and neither is
  `apply.yml` itself, `plan.yml`, `bin/` or `infra/`.
- The IAM policy simulator note. It is already in the runbook and in
  `infra/terraform/shared/policies/README.md`.
- The plan comment body over 65536 characters.
- Any change to greeter-core or to the API the file describes. The Gemfile and
  `Gemfile.lock` do not change.
- Changing the existing requirements of `terraform-deploy` or `drift-detection`.
- Changing what the gate or the drift plan prints, or any other summary text.

## Impact

- Repos: greeter-http only. greeter-core is not affected.
- Changed: `vendor/greeter-core-api.md`, `.github/workflows/cd.yml`,
  `.github/workflows/drift.yml`, `docs/runbooks/adopt-terraform.md`, and the
  test files listed above plus their fixtures under `spec/fixtures/`.
- Merging this change does not start `apply.yml`: none of its paths change. It
  changes `cd.yml` and `drift.yml`, which run on a release dispatch and nightly.
- A Dependabot pull request that raises `greeter-core` fails the new check until
  `vendor/greeter-core-api.md` is refreshed. This is intended (design.md D2).
