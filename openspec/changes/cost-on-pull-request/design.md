## Context

`plan.yml` plans stage and prod on each pull request with the read-only role
`greeter-http-plan`, and keeps the plan, its JSON and every value on the runner
(plan-on-pull-request design.md). `greeter-infra-modules` posts an Infracost
cost comment on its own pull requests with `.github/workflows/cost.yml` and a
static `infracost.yml`. This change adds the same comment here, for the one
root `infra/terraform/greeter-http` in its two environments.

The repository is public. The cost job runs the pull request's own Terraform
code through a third-party scanner and holds one secret, so its trust surface
is kept as small as the plan job's.

## Goals / Non-goals

Goals: a reviewer sees the monthly cost of stage and prod, and the change in
cost, in one pull request comment, with no AWS access in the job.

Non-goals: see proposal.md. conftest, the plan policies, `plan.yml`,
`bin/tf-check`, the CI `Terraform` job and `policy/` are the later change
`policy-on-pull-request` and are not touched here.

## Workflow outline

`cost.yml`, name `Cost`, on `pull_request` types `opened`, `synchronize`,
`reopened`, top-level `permissions: {}`. No workflow-level `env`, no
`defaults`, no `concurrency` (D7).

One job, id `infracost`, `name: Infracost`, `runs-on: ubuntu-24.04`,
`timeout-minutes: 10`, `permissions` `contents: read` and
`pull-requests: write`. Four steps, in this order:

1. `actions/checkout` of `github.event.pull_request.base.sha` into `base`,
   `persist-credentials: false`.
2. `actions/checkout` of `github.event.pull_request.head.sha` into `head`,
   `persist-credentials: false`.
3. "Check the Infracost token", `id: token`, `env` only
   `HAS_TOKEN: ${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN != '' }}`. Its
   `run` writes `present=true` to `$GITHUB_OUTPUT` when `HAS_TOKEN` is exactly
   `true`. Otherwise it writes `present=false` and prints exactly
   `::notice::The Infracost token is empty (a fork or Dependabot pull request, or the secret is not set), so the cost estimate is skipped.`
   and exits 0.
4. "Infracost diff", `if: steps.token.outputs.present == 'true'`,
   `uses: infracost/actions/diff@57439dfedd082925ec2ea437469312b772518f17 # v5.0.2`,
   `with` `api-key: ${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN }}`,
   `version: sha256:ee7fa104b8e611ee7950bff2b933b41f9a142f75e1cb72d5f521cc96be3de967`,
   `base-path: base`, `head-path: head`.

`infracost.yml` at the root:

```yaml
version: "0.3"

projects:
  - name: greeter-http-stage
    path: infra/terraform/greeter-http
    type: terraform
    terraform:
      var_files:
        - stage.tfvars
  - name: greeter-http-prod
    path: infra/terraform/greeter-http
    type: terraform
    terraform:
      var_files:
        - prod.tfvars
```

The `var_files` paths are relative to the project `path`, so the bare file
names are right (Infracost config file documentation, "Static config file
project parameters"). Version 0.3 does not check the names of nested keys, so a
misspelled key is silently ignored. The test therefore pins the spelling.

## Decisions

### D1. Infracost reads the Terraform code, not the plan

Infracost can price a `terraform show -json` plan, but that plan exists only in
the plan jobs, which hold the OIDC role and keep every plan value on the runner
(plan-on-pull-request, "Plan output goes only to a file"). Handing the JSON to
the cost job would need an artifact, which that requirement forbids on a public
repository, or would move the cost step into the plan job, which gives a
third-party container the plan role's credentials.

Reading the code needs neither. The Infracost job checks out the base and the
head, holds no AWS access (S2) and sends nothing from a plan anywhere. The cost
of this choice is accuracy: Infracost evaluates the HCL without a state or
provider, so a value that comes from a data source or a computed attribute is
unknown to it. The greeter-http root takes every value from a tfvars file, so
the gap is small here.

The root has three variables with no default and no tfvars entry: `release_tag`,
`root_ref` and `lambda_zip`. `infracost.yml` does not set them, as decided for
this change. The Lambda function's cost does not depend on them. If Infracost
reports an error for them on the first test pull request (runbook step 2), the
fix is a `terraform: vars` entry per project in a follow-up change. I could not
check this offline.

This change's own pull request is that first test. A `pull_request` run uses
the workflow file of the pull request's merge commit, so it runs the head's
`cost.yml` before anything is merged, and its Infracost comment shows whether
Infracost priced the root without the three variables. Two conditions apply:
the secret must be set first (runbook step 1), because a run with an empty
token writes the notice and prices nothing, and the base has no `infracost.yml`,
so Infracost auto-detects the base's projects while the head uses the file. Read
the per-project costs of the head in that comment; the difference against the
base is not a clean comparison for this one pull request. I could not check
offline how auto-detect names or groups the base's projects.

### D2. The token is read only in the diff step

The secret reaches exactly one step as a value: the diff step's `api-key`
input. The action declares `api-key` as an input, not as an environment
variable, so the value arrives in `with`, not in the step's `env`. The action
then exports it, inside its own scan step, to the container as
`INFRACOST_CLI_AUTHENTICATION_TOKEN`. Nothing in `cost.yml` sets that name.

A step `if:` cannot read the `secrets` context, so something must decide
whether the token is empty. That is the step "Check the Infracost token". Its
`env` holds `secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN != ''`, which GitHub
evaluates to the string `true` or `false` before the step runs. The step
receives a boolean, not the value. The secret's name therefore appears twice in
`cost.yml`: in that comparison and in `api-key`. The requirement and its test
state this count, so a third mention fails.

This is the sibling's pattern. The sibling check step compares the secret to
`''` in `env` as well.

Why the check fails closed: only the exact string `true` writes
`present=true`. An empty, unset or odd `HAS_TOKEN` writes `present=false` and the
notice, so a surprise skips the diff and never runs it.

For a pull request from a fork or from Dependabot, GitHub passes an empty value
for a repository secret, so the notice is written and the diff step is skipped.
The job still passes, and the check is not required, so neither blocks a merge.

### D3. Where the pins come from

The action SHA and the image digest are copied from this file of the sibling
repository:

`/Users/bonsuadam/code/greeterhq/greeter-infra-modules/.github/workflows/cost.yml`

The working tree there is detached at the tag `v0.1.0`, which predates the
file, so the path does not exist on disk. I read it from the branch `main`
(`git show main:.github/workflows/cost.yml`, last changed by commit
`1a011aa5d45e1b405a61b4cb9adb0509dacbba5e`, "feat(add-cost-estimates):
Infracost comment on pull requests (#10)"). The same two values are asserted in
the sibling's `policy/tests/infracost-action-is-pinned-and-token-is-scoped_test.rego`
on `main`.

- Action: `infracost/actions/diff@57439dfedd082925ec2ea437469312b772518f17`,
  comment `# v5.0.2`.
- Image: the `version` input is `sha256:ee7fa104b8e611ee7950bff2b933b41f9a142f75e1cb72d5f521cc96be3de967`.
  At that action SHA, a `sha256:` value makes the action run
  `ghcr.io/infracost/ci@<digest>`; its default tag `2` is mutable.

`bin/check-action-pins` reads only `uses:` lines, so it passes a diff step with
no `version` or the wrong one. The test asserts the exact SHA, the exact
comment and the exact digest (S3).

A weekly Dependabot `github-actions` update will propose a new SHA for
`infracost/actions/diff`, and the exact-SHA test will fail on that pull request
until the test, the sibling and the digest are updated together. This is the
intended brake. `.github/dependabot.yml` is not changed here.

### D4. No `closed` trigger

The sibling also runs on `closed`, so the Infracost dashboard marks the pull
request merged or closed. The requirement for this change lists only `opened`,
`synchronize` and `reopened`. The action derives the status `OPEN` for those
events, so the dashboard keeps a merged or closed pull request as open. This
is a dashboard-only effect. It does not affect the comment.

### D5. Runner and timeout

`ubuntu-24.04` and `timeout-minutes: 10` are the sibling's values. The action
runs a `linux/amd64` container with `docker run` and fails on a runner with no
Docker; the GitHub-hosted Ubuntu runner has it.

### D6. Which config file Infracost uses

The CLI uses `infracost.yml` in the repository root before anything configured
in Infracost Cloud (Infracost documentation, "Config file", CI/CD
integrations). The checked-in file therefore wins in this job. A template named
`infracost.yml.tmpl` would be read by Infracost Cloud runs before the static
file, so the spec forbids any other config file name at the root.

### D7. No concurrency group

`plan.yml` cancels a superseded run per pull request. The cost job updates one
comment, so a superseded run costs a few minutes and cannot leave a wrong
comment for long. Not adding a group keeps the workflow equal to the sibling.

### D8. The pull request's own Terraform is evaluated

The container parses the head's HCL, including the module sources it names. The
modules are `git::https://github.com/greeterhq/greeter-infra-modules.git//…`
over HTTPS. The job has no credentials for git (`persist-credentials: false`),
so it works only if that repository is public. I did not check its visibility.
If it is private, the first test pull request fails and the fix is a separate
decision.

This change's own pull request proves this too, before merge: the head's
`cost.yml` runs on it (D1), so an Infracost comment with costs for both
projects shows that the module sources were fetched without credentials. A
failed diff step or an error about a module source means the repository is
private.

### D9. Same-repository pull requests may run the head's Terraform with the token (accepted)

Decision: accept the risk in S6. Only the owner can push branches to this
repository, which is the same trust `plan.yml` relies on for the plan role. The
token is revocable and is not an AWS credential (S1). There is no environment
gate and no label gate on the job. The review rule stays in the runbook.

### D10. No CODEOWNERS, and the review rule is a convention

The ruleset `main-protection` requires a pull request with 0 approvals, and
the owner is the only maintainer. No CODEOWNERS file is added. The runbook
warning about changes under `.github/workflows/`, to `infracost.yml` and under
`infra/terraform/` stays, as a rule the owner applies to their own pull
requests and to any later contributor's, and the ruleset does not enforce it.

### D11. The token is treated as valid for the whole Infracost organization

Decision: assume the CLI v2 token `greeter-http-ci` works for every project of
the Infracost organization, and accept that. The organization holds only the
cost runs of public `greeterhq` repositories, so a leak exposes no private
data. A separate token per repository still makes revocation independent.

### D12. The workflow-wide ban also covers the bracket form of secrets

Decision: the requirement "No workflow uses pull_request_target, secrets:
inherit or toJSON(secrets)" also bans `secrets[` with any key, spacing or
letter case, as the sibling's policy does. The scenario "The check catches each
form" gains a fixture for it (`SECRETS [ 'Any_Key' ]`), and task 1.3 lists it.

I searched the six current workflows (`cd.yml`, `ci.yml`, `drift.yml`,
`plan.yml`, `slo-report.yml`, `smoke-prod.yml`) with a case-insensitive
`secrets[[:space:]]*\[`. It found nothing (grep exit 1, recorded in
`/tmp/bracket.txt`), so the new ban does not fail any current file.

Not covered: `format(…, secrets)`, `join(secrets, …)` and other whole-object
uses of `secrets`. The decision extends the ban to the bracket form only.

### D13. The Actions approval setting is off

The owner checked "Allow GitHub Actions to create and approve pull requests"
with `gh api` and it is off. I did not run or repeat that check. The runbook
keeps the `gh api repos/greeterhq/greeter-http/actions/permissions/workflow`
check (S5) so the user can read the setting again after any change to the
repository's settings.

## Security considerations

The repository is public and the job runs the pull request's own code through a
scanner, so each item below states the risk and the fix. Fixes that need code
are tasks in tasks.md group 2, and each has a test in group 1.

### S1. A branch of this repository can change cost.yml and read the token

With `pull_request`, a pull request from a branch of this repository runs the
`cost.yml` of its own head, and GitHub gives it repository secrets. A person
with write access can edit `cost.yml` to send the token somewhere. Log masking
does not stop that. The same holds for `plan.yml` and the plan role (see the
runbook section "Plan on pull request").

This cannot be closed in code. The fix limits the damage and sets a rule:

- The secret is a CLI v2 token named `greeter-http-ci`. It is revocable in
  Infracost Cloud and is not an AWS credential, so a leak gives no access to
  AWS.
- The runbook has a rotation step (revoke, create the same name again, set the
  secret again, re-run the check) so that a suspected leak has a written
  repair.
- The runbook tells the reviewer to read any change under `.github/workflows/`,
  to `infracost.yml` and under `infra/terraform/` before approving it (S6 says
  why the last two matter). The ruleset `main-protection` requires a pull
  request with 0 approvals and there is no CODEOWNERS, so the review is a
  convention the owner applies, not a control (D10).
- The token belongs to the Infracost organization and is treated as valid for
  every repository of that organization, including the sibling's. A separate
  token per repository, as here, makes revocation independent, but does not
  narrow what one token can do. The owner accepted this (D11).
- The secret is set as a repository Actions secret and not as a Dependabot
  secret, so Dependabot pull requests get an empty value (D2).
- No fork pull request gets the secret, because GitHub withholds it.

Tasks: 1.5 (the runbook test for the warning and the token's properties) and
2.3 (the runbook section).

### S2. The Infracost action forwards AWS_, TF_VAR_ and GIT_ names into the container

The action's scan step passes every environment name that starts with
`INFRACOST_`, `TF_VAR_`, `TF_TOKEN_`, `AWS_`, `ARM_`, `GOOGLE_` or `GIT_` into
the `ghcr.io/infracost/ci` container, and mounts `~/.aws` and `~/.gitconfig`
when they exist (action.yml at the pinned SHA). The container parses the pull
request's Terraform, so anything it forwards is exposed to that code.

The job must therefore have nothing to forward:

- no `id-token` permission and no `aws-actions/configure-aws-credentials`, so
  no `AWS_*` name or `~/.aws` file exists;
- no `env` at the workflow, job or step level that sets an `AWS_`, `TF_VAR_` or
  `GIT_` name;
- `persist-credentials: false` on both checkouts, so no token stays in the
  checkout's git config;
- no `environment` on the job.

The names `TF_TOKEN_`, `ARM_` and `GOOGLE_` are not in the requirement the user
set. No step of this job sets them, and the test for `AWS_`, `TF_VAR_` and
`GIT_` is written as one pattern list so adding them later is a one-line
change. I did not add them to the requirement.

Tasks: 1.1 (test: the job has no AWS access) and 2.1 (write `cost.yml` that
passes it).

### S3. The image digest is not covered by bin/check-action-pins

`bin/check-action-pins` checks `uses:` lines only. A `version` input that is
missing, set to the mutable tag `2`, or set to another digest passes it, and
the job would then run an unreviewed image with the token.

The fix is a test that asserts the exact action SHA, the exact `# v5.0.2`
comment and the exact `version` digest, plus fixtures for a tag, another SHA,
another digest and a missing `version` that the same check must reject (so the
test cannot pass because it never looks). `bin/check-action-pins` is not
changed.

Tasks: 1.6 (the pin tests) and 2.1.

### S4. The empty-token notice must be fixed text

The check step runs in every pull request, including those from forks, where
the pull request controls the branch name, the title and the author. The notice
is a workflow command, so any interpolated text could inject another command.

The fix: the `run` body holds no `${{` and no `$` expansion inside the
`::notice::` line, and the line is one literal. The step's only input is
`HAS_TOKEN`, and only the exact string `true` is treated as true. The test runs
the body sealed and compares the standard output with the one expected line,
and checks that no other `HAS_TOKEN` value changes it.

Tasks: 1.2 (the check-step tests) and 2.1.

### S5. The job's GITHUB_TOKEN reaches the container and can write to the pull request

The action passes its `github-token` input, which defaults to the job's
`GITHUB_TOKEN`, into the container as `GITHUB_TOKEN`. That token has
`pull-requests: write`, so code in the container can comment on, edit and label
pull requests. If the repository setting "Allow GitHub Actions to create and
approve pull requests" is on, the same token can approve one. The owner
reports it is off (D13). The action also
has the inputs `repo-url`, `pr-number`, `github-owner`, `github-repo` and
`github-token`, which can point the comment, and a token with write access,
at another repository.

The fixes:

- `permissions` stay at `contents: read` and `pull-requests: write`, and
  nothing else (already in the spec).
- The diff step's `with` has exactly four keys: `api-key`, `version`,
  `base-path` and `head-path`. A test fails for any other input, so nobody can
  swap in a personal token or redirect the comment without a spec change.
- The runbook has the user read
  `gh api repos/greeterhq/greeter-http/actions/permissions/workflow` and expect
  `can_approve_pull_request_reviews` false and `default_workflow_permissions`
  read. The agent does not run it, and the setting is not changed here.

The approval of a stateful destroy in `plan.yml` is not affected: it needs an
admin or maintainer to have added the label last, and the Actions bot is
neither.

Tasks: 1.2 (the `with` keys), 1.5 (the runbook check), 2.1 and 2.3.

### S6. The head's Terraform runs in a container that holds the token

Infracost evaluates the pull request head's HCL, `infracost.yml` and module
sources inside the container. The container's environment holds
`INFRACOST_CLI_AUTHENTICATION_TOKEN` and `GITHUB_TOKEN` (S5). Terraform's
`file()` function reads any path the container can see, for example
`/proc/self/environ`, and a `for_each` key built from it appears in a resource
address, which the comment and the dashboard show. A `terraform.source_map` in
`infracost.yml` can also redirect a module source. The action mounts only the
workspace into the container, so host files outside it are not exposed, but the
container's own environment is.

I could not check offline whether Infracost's evaluator blocks reading
`/proc` or paths outside the workspace, so this is treated as possible. The
reach is the same as S1: it needs a pull request from a branch of this
repository, because GitHub withholds the secret from forks. It differs from S1
in what review has to catch: a reviewer who reads only `.github/workflows/`
misses it, because the code is in a `.tf` file or in `infracost.yml`.

The fixes that need code are small:

- The runbook warning and its test cover `infracost.yml` and
  `infra/terraform/` as well as `.github/workflows/` (spec scenario "The
  section says which changes need review").
- The token stays revocable and low in power (S1), and the runbook has the
  rotation step.

The owner decided not to gate the job further, with no environment and no label
gate (D9).

Tasks: 1.5 and 2.3.

### S7. The "named in two places" test must not be bypassed by letter case or brackets

GitHub reads secret names case-insensitively, and `secrets['NAME']` is the same
as `secrets.NAME`. A test that counts the exact spelling `secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN`
would miss `secrets.infracost_cli_authentication_token` in a third step, and
the token would reach it unseen.

The fix: the count matches the name in any letter case and in both forms, and
the scenario includes fixtures for a lower-case dot form and a bracket form
that the matcher must count. The bracket form is also banned in every workflow
(D12), so the fixture is the only place it can appear.

Tasks: 1.2 and 1.3.

## Risks and open points

- The three variables without a default (D1) may make Infracost warn or price
  the Lambda function at zero. The first test pull request shows it.
- The pins and Dependabot (D3): an Infracost action bump is a manual change.
- Infracost Cloud receives the resource configuration of the head and base
  Terraform, and the pull request's title, author, labels and branch. The
  repository is public, so the code is already public. The tfvars hold live
  names and the account id, which are in the repository already. No plan value
  and no state value is read.
- `closed` is not handled (D4).
- The sibling test cannot run in this repository's CI, because the sibling is
  not checked out there. D3 records the source instead, and the test asserts
  the values.
