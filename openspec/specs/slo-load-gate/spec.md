# slo-load-gate Specification

## Purpose
Checks both SLOs with a k6 load run against the stage URL before a release can be
offered for prod approval, and restores dev when the run breaches them.

## Requirements

### Requirement: The k6 script enforces both SLOs

`perf/k6/slo.js` SHALL define thresholds for both SLOs, built from
`perf/k6/slos.json` (the export of `docs/slos.yaml`): the 95th percentile of `http_req_duration` for expected
responses below the latency objective, and the rate of 5xx responses at or below
the error budget. A request counts as an expected response for any status from
200 to 499. The thresholds SHALL apply to all k6 requests, which are synthetic.

#### Scenario: Latency at or above the objective breaches the threshold

- **WHEN** the k6 p95 of `http_req_duration` for expected responses is `300` ms or more
- **THEN** the latency threshold is breached and k6 exits non-zero

#### Scenario: A 5xx response breaches the availability threshold

- **WHEN** one `503` is returned among 600 measured requests
- **THEN** the 5xx rate is above `0.001`, the availability threshold is breached and k6 exits non-zero

#### Scenario: Responses in the 4xx range are not failures

- **WHEN** a request returns `422` or `409`
- **THEN** it counts as an expected response and not as a 5xx

### Requirement: The k6 load is bounded and its warm-up is not measured

The script SHALL send requests at a constant arrival rate of at most 10 per second
for 60 seconds, below the stage's route throttle of 25 requests per second. A warm-up
phase before the measured phase SHALL send requests that are excluded from the
thresholds. Every request SHALL carry a fresh `Idempotency-Key`.

#### Scenario: Load stays below the route throttle

- **WHEN** the script's scenarios are read
- **THEN** the measured phase has a constant arrival rate of at most `10` iterations per second for `60` seconds

#### Scenario: Warm-up is excluded

- **WHEN** the thresholds are read
- **THEN** they select only requests tagged with the measured phase, and the warm-up requests carry a different phase tag

#### Scenario: Every request has a fresh idempotency key

- **WHEN** the script builds a request
- **THEN** it sets an `Idempotency-Key` header that differs from every earlier request's

### Requirement: Synthetic traffic is excluded from the SLI but included in the k6 thresholds

Every k6 request SHALL send `X-Greeter-Synthetic: true`. The service records such
requests with `Synthetic=true`, which the SLI never reads, while k6 evaluates its
thresholds over them.

#### Scenario: k6 requests are counted by k6 and not by the SLI

- **WHEN** the script sends a request
- **THEN** the request carries `X-Greeter-Synthetic: true`, k6 evaluates its latency and status against the thresholds, and the request is outside the availability SLI because the SLI selects `Synthetic=false`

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
