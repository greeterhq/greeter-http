## MODIFIED Requirements

### Requirement: Pact sources and result publishing
The system SHALL fetch pacts from the Pact Broker named by the repository variable `PACT_BROKER_BASE_URL`, with consumer version selectors `mainBranch`, `deployedOrReleased` and `matchingBranch` and with pending pacts enabled. The provider version SHALL be the git sha and the provider branch SHALL be the branch name. Verification results SHALL be published only when `PACT_PUBLISH_VERIFICATION_RESULTS` is `true`, which CI sets only in the `contract-publish` job.

#### Scenario: Pull request run does not publish
- **WHEN** the `contract` job runs, for example for a pull request, a push to a branch other than `main`, a tag push or a `workflow_dispatch` on a ref other than `main`
- **THEN** `PACT_PUBLISH_VERIFICATION_RESULTS` is `false` and no result is published to the broker

#### Scenario: Main run publishes
- **WHEN** the `contract-publish` job runs for a push, the scheduled run or a `workflow_dispatch` on `main`
- **THEN** `PACT_PUBLISH_VERIFICATION_RESULTS` is `true` and the result is published with the commit sha as provider version and `main` as provider branch

### Requirement: Contract jobs in CI
The system SHALL run provider verification on every push, pull request, scheduled run and `workflow_dispatch`, never on `repository_dispatch`. `contract-publish` SHALL run when `github.ref` is `refs/heads/main` and the event is `push`, `schedule` or `workflow_dispatch`; `contract` SHALL run for every other event. In both jobs the verification step SHALL set `-o pipefail` and pipe `bundle exec rspec -t pact spec/pact/consumers` into `bin/pact-pending-warnings`.

#### Scenario: Contract job triggers
- **WHEN** a pull request, a push to a non-main branch, a tag push, or a `workflow_dispatch` on a ref other than `main` occurs
- **THEN** the `contract` job runs `bundle exec rspec -t pact spec/pact/consumers` and `contract-publish` does not run

#### Scenario: Main push triggers the publishing job
- **WHEN** a push to `main` occurs
- **THEN** `contract-publish` runs `bundle exec rspec -t pact spec/pact/consumers` and `contract` does not run

#### Scenario: Dispatch on main triggers the publishing job
- **WHEN** `ci.yml` is dispatched with `workflow_dispatch` on `main`
- **THEN** `contract-publish` runs and `contract` is skipped

#### Scenario: Scheduled run triggers the publishing job
- **WHEN** the scheduled run starts
- **THEN** `contract-publish` runs and `contract` is skipped

#### Scenario: Verification step keeps the verifier's exit code
- **WHEN** the verification step script of `contract` or `contract-publish` runs with a stub `bundle` that prints the pending-failures output and exits 0, and again with a stub that exits 1
- **THEN** the first run exits 0 and prints the two `::warning` lines, and the second run exits non-zero

### Requirement: Unprivileged verification uses a read-only token
The system SHALL run every `contract` job, which covers pull requests, non-main pushes, tag pushes and dispatches on refs other than `main`, with `secrets.PACT_BROKER_READ_TOKEN`, a read-only repository secret, and with `PACT_PUBLISH_VERIFICATION_RESULTS=false`.

#### Scenario: Pull request job has no read/write token
- **WHEN** the `contract` job runs
- **THEN** the job declares no `environment`, references `PACT_BROKER_READ_TOKEN` and does not reference `PACT_BROKER_TOKEN`

## ADDED Requirements

### Requirement: Pending pact failures are reported as warnings
`bin/pact-pending-warnings` SHALL pass its input bytes through unchanged between `::stop-commands::<random token>` and `::<token>::`, parse an ANSI-stripped, scrubbed UTF-8 copy, then print one `::warning::` per entry under `Pending Failures:` naming the provider state and description, with `%`, CR and LF escaped. On a parse error it SHALL print one fixed warning instead. It SHALL always exit 0.

#### Scenario: Pending pact fails verification
- **WHEN** `bin/pact-pending-warnings` reads verifier output, with ANSI colour codes, that lists two entries under `Pending Failures:` and ends with "There were 2 non-fatal pact failures on pending pacts or interactions"
- **THEN** it passes the input through unchanged, prints exactly two `::warning` lines, one naming "no greetings for ada" and "a new greeting for ada" and one naming "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b" and "a replay of the greeting for ada", and exits 0

#### Scenario: Clean verification has no warning
- **WHEN** `bin/pact-pending-warnings` reads verifier output with no `Pending Failures:` section
- **THEN** it passes the input through unchanged, prints no `::warning` line and exits 0

#### Scenario: Warning text is escaped
- **WHEN** a pending failure's provider state or description contains `%`, CR or LF
- **THEN** the `::warning` line carries them as `%25`, `%0D` and `%0A`, so each warning stays one line and one workflow command

#### Scenario: Workflow commands in verifier output are ignored
- **WHEN** the verifier output contains lines such as `::error::` or `::add-mask::`
- **THEN** they are passed through between `::stop-commands::<random token>` and `::<token>::`, so the runner acts on none of them, and the script's own warnings come after the resume line

#### Scenario: Invalid UTF-8 is scrubbed and still reported
- **WHEN** the verifier output contains an invalid UTF-8 byte sequence, such as `\xFF\xFE` in a mismatch line
- **THEN** the raw bytes are passed through unchanged, a scrubbed copy is parsed, the per-entry `::warning` lines are printed, and the script exits 0

#### Scenario: Unparseable verifier output still passes
- **WHEN** the parser raises while the script reads the verifier output
- **THEN** the input bytes are passed through unchanged, one fixed warning "could not parse verifier output; see the log" is printed instead of the per-entry warnings, and the script exits 0

### Requirement: Broker verification logs no HTTP wire output
Provider verification against the Pact Broker SHALL run with `log_level` `:warn` or quieter. It SHALL write no DEBUG log line, no Net::HTTP wire output and no `Authorization` header value to stdout, including for requests the verifier's broker proxy forwards. greeter-http's Actions logs are public.

#### Scenario: Broker verification runs at warn
- **WHEN** `GreeterPact.broker_opts` is built and a request carrying an `Authorization` header is proxied through the verifier's broker proxy to a loopback broker
- **THEN** `log_level` is `:warn` or quieter, and stdout has no DEBUG line, no Net::HTTP wire line and no part of the `Authorization` value
