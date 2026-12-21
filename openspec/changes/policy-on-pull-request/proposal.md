## Why

The plan jobs of `plan.yml` show a reviewer what a pull request would change and
fail an unapproved stateful destroy. They do not judge the planned configuration.
The change `plan-policies` is merged and archived. `main` now holds the nine
rules in `policy/plan/`, `bin/install-conftest`, and the `conftest verify` run in
`bin/tf-check` and the `Terraform` CI job (specs `plan-policies` and
`terraform-stack`). Nothing runs those rules on a plan yet. This change runs them
in each plan job.

## What Changes

- **`plan.yml`, install.** Each plan job runs the step `Install conftest`
  (`bin/install-conftest` of the base checkout, never of the pull request head)
  after `hashicorp/setup-terraform` and before the AWS credentials, and calls the
  binary as `$RUNNER_TEMP/conftest/conftest`.
- **`plan.yml`, policy step.** After the plan and before the approval lookup, the
  step `Check the plan against the policies` runs conftest on the plan JSON with
  the policies of the base checkout, under `env -i` with only `PATH`, `HOME` and
  `XDG_DATA_HOME`, the last two the same new empty `mktemp -d` directory. It
  prints nothing, exits 0 even on a denial, and writes its result to
  `tmp/policy-<env>.txt`. The only lines are `policy: pass`,
  `policy: <rule-id>: <address>` and `policy: error`. No attribute value is
  printed or written.
- **`plan.yml`, gate.** The existing `bin/tf-plan-check` gate stays and still
  runs. The gate step appends the lines of the result file to the report, so the
  summary, the job output and the comment hold them, and fails the job on any
  denial, on `policy: error`, or when the result file or a valid line is missing.
- **`plan.yml` relevant paths.** `policy/` is not added: the plan of a pull
  request uses the policies of its base, so a pull request that changes only
  `policy/` plans nothing.
- **Runbook.** A section "Policy on pull request" in
  `docs/runbooks/adopt-terraform.md`, with a fix for each of the nine rule ids.
- **Tests** for every requirement, listed in `tasks.md` group 1.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `plan-on-pull-request`: three new requirements (the install and policy steps
  with the gate, policy not a relevant path, and the runbook section), and two
  modified requirements: "Plan output goes only to a file" (policy output goes
  only to files, and the summary and the comment hold the `policy:` lines) and
  "Each environment is planned at the pull request head with the deployed
  release" (the step order gains the install step and the policy step).

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected, and no
  file under `lib/` changes. `greeter-infra-modules` is not touched.
- Changed files: `.github/workflows/plan.yml`, `docs/runbooks/adopt-terraform.md`,
  and the two existing examples the modified scenarios make stale
  (`spec/workflows/plan_workflow_spec.rb` and
  `spec/workflows/plan_workflow_steps_spec.rb`; the user opens the test guard).
- New files: the tests, support file and stub of `tasks.md` group 1.
- Not changed: `policy/`, `bin/` (all of it, including `bin/install-conftest`,
  `bin/tf-check` and `bin/tf-plan-check`), `ci.yml`, `cd.yml`, `drift.yml`,
  `cost.yml`, the shared root, the greeter-http root and its tests.
- GitHub settings: none. The two required plan checks keep their names, and no
  ruleset change is needed.
- Nothing in AWS changes, and the agent runs no command that reaches AWS.

## Non-goals

- No change to the rules, `bin/install-conftest`, `bin/tf-check` or `ci.yml`.
  `plan-policies` delivered them.
- No change to `bin/tf-plan-check`, and no replacement of the stateful-destroy
  gate: the policy check is added next to it.
- No warn mode and no exception list.
- No policy run on the shared root, because no workflow plans it on a pull
  request.
- No change to the HTTP or CLI contract.
