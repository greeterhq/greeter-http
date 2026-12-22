## ADDED Requirements

### Requirement: A release deploys only when its CI run succeeded

After validating the tag and commit and before writing its outputs, `resolve` SHALL find the `ci.yml` push run for that tag and commit, wait until it completes (poll every 15 seconds, at most 15 minutes), and require the conclusion `success` of the whole run. No run, any other conclusion, a timeout or an API failure SHALL stop the run with a fixed `::error::` message that holds no API or payload text. A failed API call MAY be retried within the 15 minutes.

#### Scenario: A CI run that already succeeded lets the release through

- **WHEN** the resolve script runs with a stubbed `gh` whose only matching run is `completed` with conclusion `success`
- **THEN** it exits 0, writes `tag` and `sha` to `GITHUB_OUTPUT`, and `sleep` is never called

#### Scenario: A CI run in progress is waited for

- **WHEN** the stubbed `gh` reports the matching run `in_progress` twice and then `completed` with conclusion `success`
- **THEN** the script exits 0, `sleep 15` was called exactly twice, and `tag` and `sha` are written once

#### Scenario: A failed CI run stops the release

- **WHEN** the matching run is `completed` with conclusion `failure`
- **THEN** the script exits 1, prints `::error::the CI run of this release did not succeed`, and writes nothing to `GITHUB_OUTPUT`

#### Scenario: A cancelled CI run stops the release

- **WHEN** the matching run is `completed` with conclusion `cancelled`
- **THEN** the script exits 1, prints `::error::the CI run of this release did not succeed`, and writes nothing to `GITHUB_OUTPUT`

#### Scenario: Only the conclusion success lets the release through

- **WHEN** the matching run is `completed` with a conclusion of `skipped`, `neutral`, `timed_out`, `action_required`, `stale`, `startup_failure`, `Success`, `success ` (trailing space) or `-` (null)
- **THEN** the script exits 1 with `::error::the CI run of this release did not succeed`, never calls `sleep`, and writes nothing to `GITHUB_OUTPUT`

#### Scenario: A malformed API answer stops the release

- **WHEN** the stubbed `gh` prints rows with too few fields, a non-numeric `id`, or a `created_at` that is not an ISO 8601 UTC time, and no valid matching row
- **THEN** the script exits 1 with `::error::the CI run of this release was not found`, its output holds none of the row text, and nothing is written to `GITHUB_OUTPUT`

#### Scenario: A release with no CI run stops

- **WHEN** the stubbed `gh` lists no run of `ci.yml`
- **THEN** the script exits 1, prints `::error::the CI run of this release was not found`, never calls `sleep`, and writes nothing to `GITHUB_OUTPUT`

#### Scenario: A run for another commit does not count

- **WHEN** every listed run is `completed` with conclusion `success` but has another `head_sha`, another `head_branch`, the event `pull_request`, or another workflow `path`
- **THEN** the script exits 1 with `::error::the CI run of this release was not found`

#### Scenario: The newest matching run decides

- **WHEN** two runs match the tag and commit, the older `completed` with `failure` and the newer `completed` with `success`
- **THEN** the script exits 0, and with the conclusions swapped it exits 1

#### Scenario: A CI run that does not finish in 15 minutes stops the release

- **WHEN** the matching run stays `in_progress` on every query
- **THEN** the script calls `sleep 15` exactly 60 times, exits 1, prints `::error::the CI run of this release did not finish in 15 minutes`, and writes nothing to `GITHUB_OUTPUT`

#### Scenario: A failed API call is retried

- **WHEN** the first call of `gh` that lists the runs fails and the second returns a `completed` run with conclusion `success`
- **THEN** the script calls `sleep 15` once, exits 0 and writes `tag` and `sha`

#### Scenario: An API failure that lasts stops the release

- **WHEN** every call of `gh` that lists the runs fails and prints a marker text on stderr
- **THEN** the script calls `sleep 15` exactly 60 times, exits 1, prints `::error::could not read the CI run of this release`, and the marker text appears nowhere in its output

#### Scenario: API text never reaches the log

- **WHEN** the stubbed payload holds a conclusion of `::error::injected` and a branch of `::warning::x`
- **THEN** the script exits 1 and its output holds no `injected` and no line starting with `::` other than its own fixed `::error::` message

#### Scenario: The resolve job can read runs and outlasts the wait

- **WHEN** `.github/workflows/cd.yml` is read
- **THEN** `resolve` has permissions of exactly `contents: read` and `actions: read`, a `timeout-minutes` greater than 15, and no other job of the workflow has an `actions` permission

#### Scenario: The CI check comes after the commit checks and before the outputs

- **WHEN** the script of the `resolve` step is read
- **THEN** its query of `actions/workflows/ci.yml/runs` comes after the comparison with `main` and before the write to `GITHUB_OUTPUT`
