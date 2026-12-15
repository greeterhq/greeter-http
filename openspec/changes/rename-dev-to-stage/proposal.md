# Proposal

## Why

greeter-http calls its pre-production environment `dev`, while the acceptance
suite, the stage ledger and PactFlow already call the same environment `stage`.
The stack `greeter-http-stage` already exists and the repository variable
`STAGE_STACK_NAME` is set, so greeter-http can now use the same name. This change
renames the environment in the CD pipeline, its tools, its trust policy and the
documents that describe them. Behaviour does not change.

This change ships together with `rename-dev-stack-references` in one pull
request from the branch `change/rename-dev-to-stage`. That change renames the
dev stack where telemetry, SLO alarms, dashboards and the CD deploy policy name
it.

## What Changes

- `.github/workflows/cd.yml`: the jobs `deploy-dev` and `restore-dev` become
  `deploy-stage` ("Deploy stage") and `restore-stage` ("Restore stage"), with
  `environment: stage`; `vars.DEV_STACK_NAME` becomes `vars.STAGE_STACK_NAME`;
  the ZAP job is named "ZAP API scan (stage)", its artifact is `zap-stage` and
  its target is `tmp/openapi.stage.yaml`; every step name and comment that says
  dev for the environment says stage. Every `needs.deploy-dev...` and
  `needs.restore-dev...` reference follows the new job ids.
- `bin/zap-target`: the argument `DEV_URL` becomes `STAGE_URL`, and dev becomes
  stage in its usage text, messages and comments. Exit codes and checks are
  unchanged.
- `bin/last-good-release`: dev becomes stage in its comments and messages.
- `trust.json`: the OIDC subject `...:environment:dev` becomes
  `...:environment:stage`, and the subjects are matched with `StringEquals`
  instead of `StringLike` (a security finding; see design.md).
- `.zap/accepted-risks.yaml` (header comment), `perf/k6/slo.js` (header
  comment), `README.md`, `docs/dast.md` and `docs/observability.md`: dev
  becomes stage where it names the environment, its jobs or its stack.
- The RSpec examples and fixtures that test these files expect the new names,
  and a new spec pins `trust.json`.
- The OpenSpec requirements that name the dev environment or a renamed job are
  modified to the new names. Requirement names and scenario headings stay
  exactly as they are, because a MODIFIED block must match them; only the text
  and scenario bodies change.

## Non-goals

- No behaviour change: job order, `needs`, `if:` conditions, permissions, pins,
  timeouts, exit codes and refusal rules stay as they are.
- No requirement is renamed, even where its name says dev.
- "dev" meaning development (dev dependencies, the local dev server) is left
  alone, as are `docs/adr/` and `openspec/changes/archive/`.
- The AWS profile default `greeter-dev` stays unchanged: it is a local profile
  name, not the environment.
- The `run:` scripts of `cd.yml` and its "Debug OIDC claims" step are unchanged
  (deferred to Wave 2; see design.md).
- The dev stack in telemetry, SLO alarms, dashboards, the CD deploy policy, the
  template comments and the cold-start gate is covered by
  `rename-dev-stack-references`, not here.
- Deleting the old `greeter-http-dev` stack or the GitHub environment `dev`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `acceptance-gated-release`: "Release tag is validated and resolved before any
  deployment", "Dev deployment is gated by the acceptance suite" and "A failed
  gate restores dev to the last recorded release" name the stage deployment and
  stack instead of dev.
- `dast-release-gate`: "A ZAP scan of dev gates promotion to prod", "bin/zap-target
  writes a copy of the API description that points at dev" and "ZAP never targets
  the prod stage" name `deploy-stage`, `restore-stage`, `STAGE_URL`,
  `tmp/openapi.stage.yaml` and `zap-stage`.
- `pact-provider-verification`: "Broker gates deployment", "Broker records the
  restored dev version" and "Pact jobs run only trusted code and inputs" name
  `deploy-stage`, "Deploy to stage" and `restore-stage`.
- `slo-load-gate`: "A k6 job gates promotion to prod" names `deploy-stage` and
  the stage API URL.

## Impact

- Repositories: greeter-http only. greeter-core is not affected. The acceptance
  suite, the ledger and PactFlow already use `stage` and need no change.
- GitHub configuration: CD runs in the GitHub environment `stage` instead of
  `dev`, and reads `vars.STAGE_STACK_NAME`.
- AWS: the CD role's trust policy must trust the `environment:stage` subject
  when this change merges (see design.md, Migration Plan).
- Tests: `spec/workflows/cd_workflow_spec.rb`, `cd_k6_spec.rb`, `cd_zap_spec.rb`,
  `pact_cd_spec.rb`, `pact_token_scope_spec.rb`, `spec/bin/zap_target_spec.rb`,
  `spec/bin/last_good_release_spec.rb` and fixtures under `spec/fixtures/zap/`
  and `spec/fixtures/workflows/`.
