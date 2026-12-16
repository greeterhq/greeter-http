# Design

## Context

See proposal.md for why. The CD pipeline (`.github/workflows/cd.yml`) deploys
every release to a pre-production stack before prod. In this repository that
environment is called `dev`: the jobs `deploy-dev` and `restore-dev` run in the
GitHub environment `dev`, deploy to `vars.DEV_STACK_NAME`, and the ZAP job
writes `tmp/openapi.dev.yaml` and uploads `zap-dev`. Everything outside this
repository that talks to the same environment (the acceptance gate's
`environment: stage`, the stage ledger, PactFlow's `--to-environment stage`)
already calls it `stage`.

Already in place, outside the repository (stated by the owner, not checked by
this change): the stack `greeter-http-stage` exists and the repository variable
`STAGE_STACK_NAME` is set. The owner sets the GitHub environment `stage`'s
deployment branch and tag rules before merge.

This change ships with `rename-dev-stack-references` in one pull request from
`change/rename-dev-to-stage`, based on `main` at
`a3b56b8ad67b69e328abc4d6ff33e4b8f0cddf40`.

## Goals / Non-Goals

**Goals:**
- Every name that means the pre-production environment, its jobs or its stack
  says stage in `cd.yml`, `bin/zap-target`, `bin/last-good-release`,
  `trust.json`, `.zap/accepted-risks.yaml`, `perf/k6/slo.js` (header comment),
  `README.md`, `docs/dast.md` and `docs/observability.md`.
- The tests that check those files expect the new names.
- `trust.json` is pinned by a spec (S2, S8, S9).

**Non-Goals:**
- Any change in what the pipeline does. The job graph (`needs`), `if:`
  conditions, permissions, pins, timeouts, outputs (other than the job ids they
  are read through), `run:` script structure, exit codes and refusal rules stay
  the same. The "Debug OIDC claims" step stays.
- Renaming requirements or scenario headings (D2).
- The AWS profile default `greeter-dev` (in `perf/cloudwatch_init_duration.rb`,
  `README.md` and `.kiro/settings/mcp.json`) stays unchanged: it is a local
  profile name, not the environment.
- The stack references in telemetry, SLO, deploy-policy and template files
  (`rename-dev-stack-references`).

## Decisions

### D1. Rename the job ids, not just their display names

`deploy-dev` and `restore-dev` become `deploy-stage` and `restore-stage`. Every
`needs:` list, `needs.<job>.result`, `needs.<job>.outputs.*` and the
`record-restore` condition follow. The job graph is the same graph with two
nodes renamed. Alternative considered: keep the ids and change only `name:`.
Rejected because the specs, tests and docs refer to the ids, so they would keep
saying dev.

### D2. Requirement names and scenario headings that say dev are kept (accepted by the owner)

The owner accepted that these names and headings keep "dev". Each MODIFIED block
keeps its main-spec requirement name, and `openspec validate --strict` matches a
MODIFIED block's scenarios to the main spec by heading, so a renamed heading is
rejected ("omits scenario(s) the current spec still has"). The requirement text
and the WHEN/THEN lines say stage.

Requirement names kept:

- acceptance-gated-release: "Dev deployment is gated by the acceptance suite",
  "A failed gate restores dev to the last recorded release"
- dast-release-gate: "A ZAP scan of dev gates promotion to prod",
  "bin/zap-target writes a copy of the API description that points at dev"
- pact-provider-verification: "Broker records the restored dev version"

Scenario headings kept (14):

- acceptance-gated-release: "Gate runs after a successful dev deployment",
  "Dev is restored after a gate failure", "Dev is restored after an SLO load
  test failure", "Dev is restored after a ZAP scan failure"
- dast-release-gate: "An unaccepted Medium or higher finding blocks prod and
  restores dev", "The dev URL is written into servers", "A non-https dev URL is
  refused", "A dev URL with credentials is refused", "The scan target comes from
  deploy-dev through env"
- pact-provider-verification: "Dev restored after a failed gate", "Dev restored
  after a failed SLO load test"
- slo-load-gate: "k6 runs after the gate against the dev stack", "deploy-dev
  exposes the API URL", "Breach blocks prod, announces nothing and restores dev"

Because no name or heading changes, no RSpec `requirement:` or `scenario:` slug
changes.

The example host in two `bin/zap-target` scenarios changes from
`dev.example.com` to `stage.example.com`, with the fixtures that use it.

### D3. `bin/zap-target` renames its argument and its internals

`DEV_URL` becomes `STAGE_URL` in the usage line, the refusal messages and the
comments. The local names follow (`check_dev_url` becomes `check_stage_url`,
`dev_url` becomes `stage_url`) so that the file has no environment use of dev.
The checks, their order and their exit codes are unchanged. In `cd.yml` the ZAP
step's env var becomes `STAGE_URL`.

### D4. Comments that equate the two names are reworded

Comments in `cd.yml` such as `run against "stage" = dev`, `(which is dev)` and
`(dev = stage)` become plain statements about stage, because the equation has
nothing left to explain. `docs/observability.md` says the gate runs against
`stage`, the stage stack.

### D5. `docs/observability.md` is edited here

The file describes both the renamed jobs (`deploy-stage`, `restore-stage`, the
k6 job's URL) and the stack ("so dev and prod ... write separate series"). Per
the owner's rule, a file that serves both changes is edited in this change, and
`rename-dev-stack-references` says so in its design.

### D6. `.zap/accepted-risks.yaml` and `perf/k6/slo.js` are included

Their header comments ("the dev scan", "the dev stage") name the environment and
serve the ZAP gate and k6 job requirements, so they are edited here.
`bin/zap-gate` ignores comments, and the k6 script's first line is a comment.

### D7. `trust.json` uses `StringEquals` and is pinned by a spec

The `sub` subjects move from `StringLike` into the `StringEquals` block next to
`aud` (S8), and a new spec pins the whole policy (S9). The subjects keep the
immutable form `trust.json` uses today, with the owner and repository IDs taken
from it:

- `repo:greeterhq@343557488/greeter-http@1411751625:environment:stage`
- `repo:greeterhq@343557488/greeter-http@1411751625:environment:prod`

GitHub sends the immutable subject for this repository
(`use_immutable_subject: true`, as recorded in `spec/support/slo_iam_check.rb`),
so the plain form `repo:greeterhq/greeter-http:environment:...` would never
match. The spec also rejects the plain form, so it cannot come back by
accident.

## Risks / Trade-offs

- [The AWS role still trusts only `environment:dev` when the new `cd.yml` runs]
  → CD fails closed at "Configure AWS credentials (OIDC)" in `deploy-stage`.
  Nothing is deployed. Apply the trust policy (Migration Plan) before the first
  release after the merge.
- [The trust policy's subjects do not match the `sub` GitHub sends] → the same
  fail-closed result. D7 keeps the immutable form GitHub sends, and Migration
  Plan step 3 checks it with the "Debug OIDC claims" output.
- [The GitHub environment `stage` lacks the rules `prod` has] → see S1.
- [Variables or secrets were set on the `dev` environment rather than the
  repository] → they would be missing in `stage`. Task 3.3 lists both
  environments' variable and secret names before merge.
- [A bulk rename also rewrites a `requirement:` or `scenario:` slug in a test
  tag] → the trace check fails the suite and names the tag. Task 4.1 runs it.
- [Scenario headings keep saying dev while their bodies say stage (D2)] →
  accepted by the owner.

## Migration Plan

1. Before merge: the owner sets the deployment branch and tag rules of the
   GitHub environment `stage`; task 3.2 then confirms they equal `prod`'s, and
   task 3.3 confirms that every variable and secret the deploy jobs read is
   available to `stage`.
2. At merge, by the owner (an IAM change, outside this pull request): update the
   CD role's trust policy from `trust.json`:
   `aws iam update-assume-role-policy --role-name greeter-http-cd-deploy --policy-document file://trust.json`.
   At the same time, re-attach the permissions policy from
   `rename-dev-stack-references`.
3. The next release deploys to `greeter-http-stage` in the GitHub environment
   `stage`. The "Debug OIDC claims" step prints `sub` ending in
   `environment:stage`, which confirms the switch to stage and that the subject
   matches `trust.json`.
4. Rollback: revert the merge commit and put the old trust policy back
   (`environment:dev`). The old stack and the `dev` environment are not deleted
   by this change, so a revert is enough.

## Security considerations

Review of this change against `.kiro/steering/security-review.md` and the
workspace rules on security and AWS adapters.

**Scope checked and found clear.** The HTTP handler, its input handling, error
bodies, logs and telemetry do not change, so the OWASP API Top 10, input
reflection, error leakage, guest-name logging and dependency confusion on
greeter-core have no new surface. The rename touches no action pin. The GitHub
App token jobs (`announce-stage`, `announce-prod`) already follow the token
rules: minted in the job that uses them, `owner: greeterhq`, one repository,
`GH_TOKEN` through `env:`, `permissions: {}`; the rename does not touch them.
The dispatch payload is still read only by `resolve`, through `env:`. The
refusal messages of `bin/zap-target` print no URL today, so renaming them
cannot add input reflection or log injection as long as their structure stays.

| # | Finding | Severity | Needs code? | Where it is handled |
| --- | --- | --- | --- | --- |
| S1 | The CD role trusts any job that runs in the GitHub environment `stage`. If `stage` has no deployment branch and tag rules, a workflow pushed on any branch could declare `environment: stage` and assume the deploy role. | High if `stage` is unprotected | No (GitHub settings, set by the owner) | Task 3.2 checks, read-only, that `stage`'s rules equal `prod`'s. |
| S2 | The trust policy must name exactly the stage and prod subjects. Dropping `environment:dev` means the old environment can no longer assume the role. | Improvement | Yes | Tasks 1.8 (spec) and 3.1. |
| S3 | Variables or secrets scoped to the `dev` environment do not carry over to `stage`. A missing `AWS_DEPLOY_ROLE_ARN` or `AWS_REGION` fails closed; a secret copied by hand could end up with wider scope than before. | Medium | No (GitHub settings) | Task 3.3 compares names only, never values. |
| S4 | Only `deploy-stage` and `restore-stage` may run in `environment: stage`; the k6 and ZAP jobs must keep no environment and no AWS credentials. A rename that touched the wrong job would widen who can assume the role. | Medium | Yes (check) | Task 3.4. |
| S5 | ZAP must still target only the stage URL from `deploy-stage` and refuse the prod host, and every ZAP and k6 request must still carry `X-Greeter-Synthetic: true`. | Medium | No (unchanged) | Existing tests in `spec/bin/zap_target_spec.rb`, `spec/workflows/cd_zap_spec.rb` and `spec/slo/k6_script_spec.rb`, run by task 4.1. |
| S6 | `${{ vars.* }}` in `run:` bodies of the deploy jobs. | Low | Yes | Deferred (see below). |
| S7 | The "Debug OIDC claims" step prints OIDC claims to the log. | Low | Yes | Deferred (see below). |
| S8 | The trust policy matches `sub` with `StringLike`, although no subject has a wildcard. A later `*` in a subject would be honoured silently; `StringEquals` treats it literally. | Low | Yes | Tasks 1.8 (spec) and 3.1. |
| S9 | `trust.json` has no test. The SLO report role's trust policy is pinned by `spec/infra/slo_iam_spec.rb`, but nothing stops a later edit from adding a subject or a wildcard to the CD role's. | Medium | Yes | Task 1.8 adds an untagged example (like the S12 to S16 checks in `spec/workflows/cd_workflow_spec.rb`); task 3.1 makes it pass. |
| S10 | `trust.json` in the repository and the policy attached in AWS can drift: nothing applies or compares them. | Low | No (an IAM action by the owner) | Workflow follow-up: apply at merge, then compare with `aws iam get-role --role-name greeter-http-cd-deploy --query Role.AssumeRolePolicyDocument`. |
| S11 | The old GitHub environment `dev` and anything scoped to it remain after the change, though the role no longer trusts it. | Info | No | Recorded; cleanup is a non-goal. |

## Deferred

Wave 2 follow-ups, decided by the owner. No task in this change.

- **S6.** The deploy, smoke and rollback steps of `deploy-stage`,
  `restore-stage` and `deploy-prod` put `${{ vars.<STACK>_STACK_NAME }}` and
  `${{ vars.AWS_REGION }}` straight into `run:` bodies, against the steering
  rule that values reach scripts through `env:`. Repository variables are set by
  admins, so this is not attacker-controlled input, but a variable holding a
  quote would break out of the shell string. The fix also changes the assertion
  in `spec/workflows/cd_workflow_spec.rb` that the stack variable appears in a
  restore `run:` body.
- **S7.** The "Debug OIDC claims" step in the stage deploy job requests an OIDC
  token with `curl` and prints its `sub`, `aud`, `repository` and
  `repository_owner` claims to the log. The token is not printed. Migration
  Plan step 3 uses it to confirm the switch to stage; remove it afterwards.

## Open Questions

None open.

- **Closed: the trust policy's subject strings.** The plain form
  `repo:greeterhq/greeter-http:environment:...` would not match the immutable
  `sub` GitHub sends for this repository. The owner decided to keep the
  immutable form `trust.json` uses now:
  `repo:greeterhq@343557488/greeter-http@1411751625:environment:stage` and
  `repo:greeterhq@343557488/greeter-http@1411751625:environment:prod`, under
  `StringEquals` next to `aud` (D7, tasks 1.8 and 3.1).
