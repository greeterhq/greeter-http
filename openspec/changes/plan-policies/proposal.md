## Why

Nothing judges the Terraform configuration that a plan would apply. A table
without deletion protection, a key without rotation, a log group that never
expires or has no key, or an IAM policy that allows every resource would plan
and pass review unseen.

This change adds the policies and the tools that test them. It does not change
`plan.yml`: running the policies on each plan is the next change,
`policy-on-pull-request`, which starts only after this one has merged. The split
exists because a pull request that adds the policy step to `plan.yml` is planned
against a base that has no `policy/` yet, so its own required checks would fail
(see design.md D7).

## What Changes

- **`policy/plan/`.** Rego policies for conftest, each with a `_test.rego` unit
  test file: nine rules for the DynamoDB table, KMS key, CloudWatch log group,
  IAM identity policies (five carriers) and admin managed policy attachments. A
  rule denies only a value that is known at plan time. Each denial message is
  exactly `<rule-id>: <resource address>`.
- **`bin/install-conftest`.** A new script. On Linux x86_64 it installs conftest
  0.71.1 from `conftest_0.71.1_Linux_x86_64.tar.gz` after checking its SHA-256,
  and fails with a fixed `::error::` message on a mismatch. On macOS it only
  checks that `conftest` is on `PATH`.
- **`bin/tf-check`.** Runs `conftest verify --policy policy/plan` first, and
  fails when a file under `policy/` uses `http.send`, `opa.runtime`,
  `net.lookup_ip_addr`, `trace` or `print`.
- **`ci.yml`.** The `Terraform` job runs `bin/install-conftest` before
  `bin/tf-check` and before `rspec --tag terraform`, so it runs `conftest verify`
  too. There is no separate verify step.
- **Tests** for every requirement, listed in `tasks.md` group 1.

## Capabilities

### New Capabilities

- `plan-policies`: the policies and their rules, the known-value rule and
  message format, and `bin/install-conftest`.

### Modified Capabilities

- `terraform-stack`: `bin/tf-check` verifies the policies and rejects four Rego
  builtins, and the `Terraform` CI job installs conftest.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected, and no
  file under `lib/` changes. `greeter-infra-modules` is read at the pinned ref
  and not changed.
- New files: `policy/plan/*.rego` and `*_test.rego`, `bin/install-conftest`, and
  the tests and support files of `tasks.md` group 1.
- Changed files: `bin/tf-check`, `.github/workflows/ci.yml`, and the existing
  example `spec/bin/tf_check_spec.rb` (a fake `conftest`; the user opens the test
  guard for it).
- Not changed: `plan.yml`, `cd.yml`, `drift.yml`, `cost.yml`,
  `bin/tf-plan-check`, the runbook, the shared root, the greeter-http root and
  its tests.
- GitHub settings: none. Nothing in AWS changes.

## Non-goals

- No change to `plan.yml`, no policy step in any plan job, and no runbook
  section. They belong to `policy-on-pull-request`.
- No policy for any other resource type, and no check of trust policies
  (`assume_role_policy`), resource policies or the KMS key policy.
- No change to the modules in `greeter-infra-modules` or to the Terraform roots
  here, and no rule is weakened or added to make a resource pass.
- No warn mode and no exception list.
- No change to `bin/tf-plan-check`.
- No change to the HTTP or CLI contract.
