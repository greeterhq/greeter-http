## MODIFIED Requirements

### Requirement: A ZAP scan of dev gates promotion to prod
`cd.yml` SHALL have a job `zap` that needs `resolve`, `deploy-stage`, `gate` and `k6`, scans only the stage stack, and fails when `bin/zap-gate` exits non-zero. `can-i-deploy-prod`, `deploy-prod`, `announce-stage` and `record-stage` SHALL each need `zap`.

#### Scenario: The scan runs after k6
- **WHEN** the `zap` job is read
- **THEN** its `needs` include `resolve`, `deploy-stage`, `gate` and `k6`

#### Scenario: Promotion jobs wait for the scan
- **WHEN** `can-i-deploy-prod`, `deploy-prod`, `announce-stage` and `record-stage` are read
- **THEN** each needs `zap` and none has an `if:` that runs it after a failed `zap`

#### Scenario: An unaccepted Medium or higher finding blocks prod and restores dev
- **WHEN** ZAP reports an alert with `riskcode` 2 or higher that has no unexpired accepted risk
- **THEN** the `zap` job fails, the `prod` approval is not requested, no `channel-released` event is sent, `record-stage` records nothing, and `restore-stage` redeploys the last good release to stage

#### Scenario: The scan step is pinned and reports without failing
- **WHEN** the scan step of the `zap` job is read
- **THEN** it uses `zaproxy/action-api-scan@5158fe4d9d8fcc75ea204db81317cce7f9e5453d`, its `docker_name` is `ghcr.io/zaproxy/zaproxy@sha256:` followed by 64 hex characters, `format` is `openapi`, `target` is `tmp/openapi.stage.yaml`, `fail_action` is `false`, `allow_issue_writing` is `false`, `artifact_name` is `zap-stage`, and it has no `rules_file_name`

#### Scenario: The scan uses the release's API description and main's tools
- **WHEN** the `zap` job is read
- **THEN** one `actions/checkout` step has no `ref` and supplies `bin/zap-target`, `bin/zap-gate` and `.zap/accepted-risks.yaml`, a second has `ref` equal to `${{ needs.resolve.outputs.sha }}`, `path: release`, `sparse-checkout: openapi.yaml`, `sparse-checkout-cone-mode: false` and `persist-credentials: false`, and `bin/zap-target` receives `release/openapi.yaml` as SOURCE

#### Scenario: The gate and the exceptions are copied out of the workspace before the scan
- **WHEN** the `zap` job is read
- **THEN** a step before the scan step copies `bin/zap-gate` and `.zap/accepted-risks.yaml` to `$RUNNER_TEMP`, and the gate step runs the copy of `zap-gate` with the copy of the accepted-risks file, not the workspace files

#### Scenario: The steps of the scan job are pinned by commit
- **WHEN** the `zap` job is read
- **THEN** every `actions/checkout`, `ruby/setup-ruby` and `zaproxy/action-api-scan` step is referenced as `owner/repo@<40 hex characters>`

#### Scenario: A stuck scan cannot hold the deploy queue
- **WHEN** the `zap` job is read
- **THEN** it has `timeout-minutes: 40`

#### Scenario: The scan job holds only what it needs
- **WHEN** the `zap` job is read
- **THEN** its permissions are exactly `contents: read`, it has no `environment` and no `aws-actions/configure-aws-credentials` step, and every `actions/checkout` step has `persist-credentials: false`

#### Scenario: The gate runs on the report and cannot be skipped
- **WHEN** the `zap` job is read
- **THEN** a step after the scan step runs `zap-gate` on `report_json.json` and the accepted-risks file, using the copies made before the scan, with no `if:` and no `continue-on-error`

### Requirement: bin/zap-target writes a copy of the API description that points at dev
`bin/zap-target STAGE_URL PROD_URL SOURCE OUT` SHALL write a copy of SOURCE to OUT with `servers` set to `[{url: STAGE_URL}]`, leaving the rest of the description unchanged. It SHALL refuse, with exit 1, a reason on stderr and nothing written, when STAGE_URL does not start with `https://` or carries credentials, or when SOURCE has a `servers` key below the top level or any `http://` or `https://` URL value.

#### Scenario: The dev URL is written into servers
- **WHEN** `bin/zap-target` runs with an https stage URL on a different host from the prod URL
- **THEN** it exits 0 and OUT has `servers` equal to `[{url: <stage URL>}]` with the same `paths` as SOURCE

#### Scenario: A non-https dev URL is refused
- **WHEN** STAGE_URL is `http://stage.example.com`
- **THEN** it exits 1 and writes the reason to stderr

#### Scenario: A dev URL with credentials is refused
- **WHEN** STAGE_URL is `https://user:pw@stage.example.com`
- **THEN** it exits 1 and writes the reason to stderr

#### Scenario: A SOURCE that points elsewhere is refused
- **WHEN** SOURCE has a `servers` key on a path item or operation, or a `$ref` whose value starts with `https://`
- **THEN** it exits 1, writes the reason to stderr and writes nothing

#### Scenario: Nothing is written on refusal
- **WHEN** `bin/zap-target` refuses, for a non-https stage URL or for a stage host equal to the prod host
- **THEN** OUT does not exist, and an OUT that existed before is unchanged

### Requirement: ZAP never targets the prod stage
The ZAP scan SHALL target only the URL `deploy-stage` outputs as `api_url`. `bin/zap-target` SHALL refuse, with exit 1, a STAGE_URL whose host equals PROD_URL's host. PROD_URL SHALL be read from the `GREETER_BASE_URL` committed in `.github/workflows/smoke-prod.yml`, with no second copy in the repository.

#### Scenario: The prod host is refused
- **WHEN** STAGE_URL has the same host as PROD_URL
- **THEN** `bin/zap-target` exits 1, writes the reason to stderr and writes nothing

#### Scenario: The same host written differently is still refused
- **WHEN** STAGE_URL's host equals PROD_URL's host apart from letter case or one trailing dot
- **THEN** `bin/zap-target` exits 1, writes the reason to stderr and writes nothing

#### Scenario: The scan target comes from deploy-dev through env
- **WHEN** the `zap` job's `bin/zap-target` step is read
- **THEN** its `env:` sets the stage URL to `${{ needs.deploy-stage.outputs.api_url }}`, and no `${{ }}` expression from `needs` appears in a `run` body

#### Scenario: The prod URL is read from smoke-prod.yml
- **WHEN** the `zap` job and the repository are read
- **THEN** the step that supplies PROD_URL reads `.github/workflows/smoke-prod.yml` and passes it to `bin/zap-target` as an argument, no step of the job writes to `$GITHUB_OUTPUT` or `$GITHUB_ENV`, and the prod API URL appears in no other tracked file under `.github/` or `bin/`
