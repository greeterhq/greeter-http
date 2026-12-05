# slo-report Specification

## Purpose
Reports the current standing of each SLO (SLI, error budget remaining and burn
rates) as a JSON file, produced weekly from CloudWatch with read-only access.

## Requirements

### Requirement: bin/slo-report writes the SLO report

`bin/slo-report` SHALL read CloudWatch through an injected metrics reader and
write `tmp/slo-report.json` with `schema` `greeterhq.slo-report.v1` and one entry
per SLO in `docs/slos.yaml`, each with `name`, `objective`, `window_days`, `sli`,
`budget_remaining`, `burn_rate_1h` and `burn_rate_6h`. It SHALL count only
non-synthetic requests of the stack named by `SLO_STACK_NAME`, read latency for
the API named by `SLO_API_ID`, and fail when either variable is unset.

#### Scenario: Report has the agreed shape

- **WHEN** the report is built from `docs/slos.yaml` and a reader that returns data
- **THEN** the file has `schema` `greeterhq.slo-report.v1` and two entries named `availability` and `latency_p95`, each with exactly the keys `name`, `objective`, `window_days`, `sli`, `budget_remaining`, `burn_rate_1h` and `burn_rate_6h`

#### Scenario: Availability figures are computed from the counts

- **WHEN** the reader returns 28-day counts of 1,000,000 requests and 500 server errors, and 1h and 6h counts of 1,000 requests with 6 server errors
- **THEN** the availability entry has `sli` `0.9995`, `budget_remaining` `0.5`, `burn_rate_1h` `6.0` and `burn_rate_6h` `6.0`

#### Scenario: Only non-synthetic requests of one stack are counted

- **WHEN** `SLO_STACK_NAME` is `greeter-http-prod` and the reader is asked for the availability counts
- **THEN** every query has the dimensions `Service=greeter-http`, `Stack=greeter-http-prod` and `Synthetic=false`, the bad count also has `Outcome=server_error`, and none has `Synthetic=true` or another stack

#### Scenario: A missing stack name fails

- **WHEN** `SLO_STACK_NAME` is unset or empty
- **THEN** `bin/slo-report` exits non-zero with a message naming `SLO_STACK_NAME`, and writes no report

#### Scenario: A missing API id fails

- **WHEN** `SLO_API_ID` is unset or empty
- **THEN** `bin/slo-report` exits non-zero with a message naming `SLO_API_ID`, and writes no report

#### Scenario: A window with no requests has no figures

- **WHEN** the reader returns 0 requests for the 28-day window
- **THEN** the availability entry has `sli` and `budget_remaining` of `null`, and a window with 0 requests has a burn rate of `null`

#### Scenario: The latency entry reports the percentile

- **WHEN** `SLO_API_ID` is `abc123` and the reader returns a 28-day API Gateway p95 latency of `212.5` ms
- **THEN** the latency query has the dimension `ApiId=abc123` in the namespace `AWS/ApiGateway`, and the `latency_p95` entry has `objective` `300`, `sli` `212.5`, and `budget_remaining`, `burn_rate_1h` and `burn_rate_6h` of `null`

#### Scenario: No AWS client is built inside the report logic

- **WHEN** the report is built with a fake reader
- **THEN** no AWS SDK class is constructed and no credentials are read; only `bin/slo-report` constructs the CloudWatch client and passes it in

### Requirement: A CloudWatch failure produces no report

A failure of the metrics reader SHALL be mapped to an error that does not name an
`Aws::` class. `bin/slo-report` SHALL print the error to stderr, exit non-zero and
leave no `tmp/slo-report.json` written by that run.

#### Scenario: CloudWatch is unavailable

- **WHEN** the reader raises the service's metrics-unavailable error
- **THEN** `bin/slo-report` exits non-zero, prints a message with no `Aws::` text to stderr, and writes no report

#### Scenario: The CloudWatch adapter maps SDK errors

- **WHEN** the CloudWatch client raises an `Aws::CloudWatch::Errors::ServiceError`
- **THEN** the adapter raises the metrics-unavailable error, and no `Aws::` constant crosses into `application/`

### Requirement: A latency query with no data is an error

The latency entry reads the API named by `SLO_API_ID`. When that query returns no
datapoints, `bin/slo-report` SHALL treat the id as wrong or the API as missing,
exit 1 with an error that names `SLO_API_ID`, and write no report.

#### Scenario: The latency query returns no datapoints

- **WHEN** `SLO_API_ID` is `nosuchid` and the latency query returns no datapoints
- **THEN** `bin/slo-report` exits 1, prints an error naming `SLO_API_ID` to stderr, and writes no `tmp/slo-report.json`

### Requirement: A weekly workflow runs the report with read-only OIDC

`.github/workflows/slo-report.yml` SHALL run on a weekly schedule and on manual
dispatch, assume an AWS role from `vars.AWS_SLO_REPORT_ROLE_ARN` through OIDC,
run `bin/slo-report` with `SLO_STACK_NAME` set from `vars.PROD_STACK_NAME`, and
upload `tmp/slo-report.json` as the artifact `slo-report`. The job SHALL NOT use a
GitHub environment, because an environment changes the OIDC `sub` claim. Every
action SHALL be pinned by a 40-character commit SHA.

#### Scenario: Triggers

- **WHEN** the workflow is read
- **THEN** it has a `schedule` trigger with a weekly cron and a `workflow_dispatch` trigger, and no other trigger

#### Scenario: Read-only permissions and no environment

- **WHEN** the workflow is read
- **THEN** its job permissions are exactly `id-token: write` and `contents: read`, the job has no `environment`, and the workflow uses no secret

#### Scenario: The artifact is uploaded

- **WHEN** `bin/slo-report` succeeds
- **THEN** `tmp/slo-report.json` is uploaded as the artifact `slo-report`, and when it fails nothing is uploaded and the run is red

#### Scenario: Every action is pinned by commit

- **WHEN** the workflow is read
- **THEN** every `uses:` is `owner/repo@<40 hex characters>`, and `aws-actions/configure-aws-credentials` takes its role from `vars.AWS_SLO_REPORT_ROLE_ARN`

#### Scenario: The report job's checkout keeps no credentials

- **WHEN** `slo-report.yml` is read
- **THEN** its `actions/checkout` step has `persist-credentials: false`

#### Scenario: Ruby comes from .ruby-version

- **WHEN** `slo-report.yml` is read
- **THEN** its `ruby/setup-ruby` step has no `ruby-version` input, so the version comes from `.ruby-version`
