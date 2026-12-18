# Spec Delta

## MODIFIED Requirements

### Requirement: A k6 job gates promotion to prod

`cd.yml` SHALL have a job `k6` that needs `resolve`, `deploy-stage` and `gate`, runs
`perf/k6/slo.js` against the stage API URL that `deploy-stage` exposes as `api_url`,
holds no AWS credentials, and fails when a threshold is breached.
`can-i-deploy-prod`, `deploy-prod`, `announce-stage` and `record-stage` SHALL
each need `k6`.

#### Scenario: k6 runs after the gate against the dev stack

- **WHEN** the acceptance gate passes
- **THEN** the `k6` job reads `needs.deploy-stage.outputs.api_url` through an `env:` entry, fails unless it starts with `https://`, and runs `perf/k6/slo.js` with that URL

#### Scenario: deploy-dev exposes the API URL

- **WHEN** the `deploy-stage` job is read
- **THEN** it has the job output `api_url` equal to `steps.smoke.outputs.api_url`, and the smoke step writes that output from `terraform output -raw api_endpoint`, the value it already resolves for `bin/smoke`

#### Scenario: A breach fails the job

- **WHEN** a k6 threshold is breached
- **THEN** the `k6` job fails and has no `continue-on-error`

#### Scenario: Breach blocks prod, announces nothing and restores dev

- **WHEN** k6 p95 is `300` ms or more against stage
- **THEN** the pipeline fails, the `prod` environment approval is not requested, no `channel-released` event is sent, `record-stage` records nothing, and stage is restored to the last good release

#### Scenario: A passing run allows prod approval

- **WHEN** the gate and the `k6` job pass
- **THEN** `can-i-deploy-prod` runs and `deploy-prod` is eligible to request approval from the `prod` environment

#### Scenario: Actions are pinned by commit

- **WHEN** the `k6` job is read
- **THEN** `grafana/setup-k6-action` and `grafana/run-k6-action` are referenced as `owner/repo@<40 hex characters>`

#### Scenario: The k6 job has no AWS credentials

- **WHEN** the `k6` job is read
- **THEN** it has no `aws-actions/configure-aws-credentials` step, no `id-token` permission and no `environment`, so no AWS credential is present while the Grafana actions and the script run

#### Scenario: The k6 job holds only what it needs

- **WHEN** the `k6` job is read
- **THEN** its permissions are exactly `contents: read`, and no `${{ }}` expression from an event or from `needs` is interpolated into a `run` body

#### Scenario: k6 is pinned and sends no usage report

- **WHEN** the `k6` job is read
- **THEN** `grafana/setup-k6-action` is given `k6-version: '2.4.0'` and the job sets `K6_NO_USAGE_REPORT: 'true'`

#### Scenario: The k6 job's checkout keeps no credentials

- **WHEN** `cd.yml` is read
- **THEN** every `actions/checkout` step in the `k6` job has `persist-credentials: false`
