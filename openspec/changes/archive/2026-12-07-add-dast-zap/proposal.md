# Proposal

## Why

The release pipeline checks behaviour (acceptance gate) and latency (k6) before prod, but nothing probes the deployed API for security weaknesses. A release with a Medium or higher finding from a dynamic scan can reach prod today. Wave 1 includes security; a DAST gate against dev closes that gap.

## What Changes

- New `zap` job in `.github/workflows/cd.yml`: an OWASP ZAP API scan of dev only, after the k6 latency gate (`needs: [resolve, deploy-dev, gate, k6]`) so its traffic cannot skew k6.
- `can-i-deploy-prod`, `deploy-prod`, `announce-stage` and `record-stage` also need `zap`. A failed scan means no prod approval request, no `channel-released` event and no stage record.
- `restore-dev` also needs `zap` and also runs when `needs.zap.result == 'failure'`; its other conditions stay.
- New `bin/zap-target DEV_URL PROD_URL SOURCE OUT`: writes a copy of the released `openapi.yaml` whose `servers` is the dev URL, and refuses a non-https dev URL or a dev host equal to the prod host.
- New `bin/zap-gate REPORT ACCEPTED [TODAY]`: reads ZAP's `report_json.json` and `.zap/accepted-risks.yaml`, blocks on any alert with `riskcode >= 2` that has no unexpired accepted risk, and keeps exit 1 for "blocked" only.
- New `.zap/accepted-risks.yaml`, an empty list with a comment explaining `pluginid`, `owner`, `reason`, `expires`. It is the only place an exception can live; no ZAP rules file is used.
- Every ZAP request carries `X-Greeter-Synthetic: true` through `ZAP_AUTH_HEADER` and `ZAP_AUTH_HEADER_VALUE`.
- RSpec examples and fixtures under `spec/fixtures/zap/` for both scripts and for the workflow wiring.

## Capabilities

### New Capabilities
- `dast-release-gate`: the ZAP scan job, its position in the pipeline, the target-description script, the gate script, the accepted-risks file, and the rule that ZAP never targets prod.

### Modified Capabilities
- `acceptance-gated-release`: dev is also restored when the `zap` job fails, and "restore does not run" now also requires the scan to have passed.
- `synthetic-traffic`: ADDED requirement that every ZAP request carries `X-Greeter-Synthetic: true`.

## Impact

- Repos touched: greeter-http only. greeter-core is not affected; nothing in `Greeter::Core` is read, reopened or changed.
- Files: `.github/workflows/cd.yml`, `bin/zap-target`, `bin/zap-gate`, `.zap/accepted-risks.yaml`, `spec/bin/`, `spec/workflows/`, `spec/fixtures/zap/`, `docs/` (a short note on accepting a risk).
- Runtime: dev receives ZAP traffic once per release. The HTTP contract, `openapi.yaml` and `infra/template.yaml` do not change.
- New third-party code in CD: `zaproxy/action-api-scan` v0.10.0 and the ZAP image, both pinned by hash. The job holds `contents: read` only and no AWS credentials.

## Non-goals

- Scanning prod, or any stage other than dev.
- Authenticated scanning, UI scanning or the ZAP baseline scan (the API has no auth and no UI).
- Opening GitHub issues from ZAP (`allow_issue_writing: false`) or failing the step from the action (`fail_action: false`); `bin/zap-gate` decides.
- A ZAP rules file, or any exception outside `.zap/accepted-risks.yaml`.
- Changing the HTTP contract, the SAM template, the dev latency alarm or the SLO definitions.
- Gating on Low or Informational alerts. They are counted and printed only.
