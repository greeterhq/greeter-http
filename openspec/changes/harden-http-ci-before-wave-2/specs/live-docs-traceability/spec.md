# Spec Delta

## ADDED Requirements

### Requirement: The functional job has a timeout
The `functional` job of `ci.yml`, named "Functional Test", SHALL set `timeout-minutes: 15`, so a hung step ends the job instead of holding the runner for the default six hours.

#### Scenario: Functional Test job times out after 15 minutes
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the job named "Functional Test" has `timeout-minutes` equal to `15`
- Maps to: `spec/workflows/ci_functional_job_spec.rb`

### Requirement: Functional job checkouts do not persist credentials
Every `actions/checkout` step in the `functional` job SHALL set `persist-credentials: false`, so the job token is not left in the checkout's git config for later steps.

#### Scenario: Every functional checkout drops the token
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the `functional` job has at least one `actions/checkout` step, and each one has `with.persist-credentials` equal to `false`
- Maps to: `spec/workflows/ci_functional_job_spec.rb`
