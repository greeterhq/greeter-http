# pact-provider-verification Specification

## Purpose
Verifies every consumer contract for provider greeter-http against the real Rack app with an in-memory counter and no AWS access. It also gates CD on the Pact Broker: can-i-deploy before each deployment, and record-deployment after each one. Broker tokens are scoped so that pull requests only ever hold a read-only token.

## Requirements

### Requirement: Verify consumer pacts against the real Rack app

The system SHALL verify every consumer pact for provider `greeter-http` against the Rack app built by the composition root (`GreeterHttp::App.build`) with an `InMemoryGreetingCounter` and the version-headers middleware. Verification SHALL be run by `bundle exec rspec -t pact spec/pact/consumers`. Provider states SHALL set up the in-memory counter directly: "no greetings for ada", "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b" and "any state".

#### Scenario: Response matches the consumer contract

- **WHEN** a consumer pact expects `201` with an integer `count` for state "no greetings for ada" and the app responds `201` with an integer `count`
- **THEN** verification passes

#### Scenario: Replay state returns the stored greeting

- **WHEN** a consumer pact for state "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b" replays that key with the same name
- **THEN** the app responds `200` and verification passes

#### Scenario: Provider state is not defined

- **WHEN** a pact names a provider state other than the three defined states
- **THEN** verification fails and does not silently skip the interaction

### Requirement: Detect breaking changes to the response body

The system SHALL fail verification when a response field a consumer contract depends on is removed, renamed or changes type.

#### Scenario: Count renamed

- **WHEN** a consumer contract expects `count` as an integer and the response renames `count` to another key
- **THEN** verification fails

#### Scenario: Count retyped

- **WHEN** a consumer contract expects `count` as an integer and the response returns `count` as a string
- **THEN** verification fails

### Requirement: Verification touches no AWS service

The system SHALL NOT call DynamoDB or any AWS service during provider verification. The in-memory counter SHALL be the only counter in the verified app.

#### Scenario: No AWS credentials or endpoint

- **WHEN** verification runs with no AWS credentials, no `GREETER_TABLE_NAME` and no network route to AWS
- **THEN** verification completes and no AWS SDK client is constructed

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

### Requirement: Read/write token is confined to the pact-broker environment

The read/write token `secrets.PACT_BROKER_TOKEN` SHALL exist only in the `pact-broker` GitHub environment, which is restricted to `main`. Only `contract-publish`, `can-i-deploy-stage`, `can-i-deploy-prod`, `record-stage`, `record-prod` and `record-restore` SHALL declare `environment: pact-broker`.

#### Scenario: Privileged jobs use the pact-broker environment

- **WHEN** `contract-publish`, `can-i-deploy-stage`, `can-i-deploy-prod`, `record-stage`, `record-prod` or `record-restore` is defined
- **THEN** it declares `environment: pact-broker` and no other job declares it

### Requirement: Broker token is passed by name

The broker token SHALL reach the pact-cli container only by name (`-e PACT_BROKER_TOKEN`) from the step's `env:`. No `${{ secrets.* }}` expression SHALL appear inside a `run:` script.

#### Scenario: Token is passed by name

- **WHEN** a job invokes `docker run` for pact-cli
- **THEN** the command passes `-e PACT_BROKER_TOKEN` (or `-e PACT_BROKER_BASE_URL`) without a value, and no `run:` block contains `${{ secrets.`

### Requirement: Broker gates deployment

The system SHALL run `pact-broker can-i-deploy --pacticipant greeter-http --version <sha from the resolve job>` in `can-i-deploy-stage` before `deploy-stage` and in `can-i-deploy-prod` before `deploy-prod`. `deploy-stage` SHALL need `can-i-deploy-stage`; `deploy-prod` SHALL need `can-i-deploy-prod`, which SHALL need the `gate` and `k6` jobs. When can-i-deploy says no, no deploy step SHALL run and no approval SHALL be requested.

#### Scenario: Stage can-i-deploy says no

- **WHEN** `can-i-deploy --to-environment stage --retry-while-unknown 6 --retry-interval 10` exits non-zero
- **THEN** `deploy-stage` is skipped, so "Deploy to stage" does not run, and no later deploy job runs

#### Scenario: Prod can-i-deploy says no

- **WHEN** `can-i-deploy --to-environment prod` exits non-zero
- **THEN** `deploy-prod` is skipped, the `prod` environment approval is not requested and "Deploy to prod" does not run

#### Scenario: Prod can-i-deploy waits for the SLO load test

- **WHEN** the `k6` job fails
- **THEN** `can-i-deploy-prod` does not run, `deploy-prod` is skipped and no approval is requested

### Requirement: Broker records stage and prod deployments

The system SHALL run `pact-broker record-deployment --pacticipant greeter-http --version <release sha>` in `record-stage` with `--environment stage` after the acceptance gate and the `k6` job pass, and in `record-prod` with `--environment prod` after `deploy-prod` and its smoke pass.

#### Scenario: Gate passes

- **WHEN** the acceptance gate and the `k6` job pass
- **THEN** `record-stage` records the release sha as deployed to `stage`

#### Scenario: SLO load test fails

- **WHEN** the acceptance gate passes and the `k6` job fails
- **THEN** `record-stage` does not run and no deployment to `stage` is recorded for the release sha

#### Scenario: Prod smoke passes

- **WHEN** the prod smoke steps pass
- **THEN** `record-prod` records the release sha as deployed to `prod`

#### Scenario: Prod smoke fails

- **WHEN** the prod smoke fails
- **THEN** `deploy-prod` fails, no deployment to `prod` is recorded, and no automatic roll-back runs: `deploy-prod` calls no `infra/rollback.sh`, and the "Deploy and roll back with Terraform" section of `docs/runbooks/adopt-terraform.md` gives the prod roll-back with Terraform and the last good tag

### Requirement: Broker records the restored dev version

`restore-stage` SHALL output `restored_sha`, the sha of the restored tag from `gh api repos/<repo>/commits/<tag>`, set before its final failing step. `record-restore` SHALL need `restore-stage`, run `if: always() && needs.restore-stage.outputs.restored_sha != ''`, and record `restored_sha` with `--environment stage`.

#### Scenario: Dev restored after a failed gate

- **WHEN** `restore-stage` redeploys the last good release, its smoke passes and it sets `restored_sha`, then fails the run
- **THEN** `record-restore` still runs and records `restored_sha` as deployed to `stage`

#### Scenario: Dev restored after a failed SLO load test

- **WHEN** the `k6` job fails, `restore-stage` redeploys the last good release, its smoke passes and it sets `restored_sha`, then fails the run
- **THEN** `record-restore` still runs and records `restored_sha` as deployed to `stage`

#### Scenario: Restore did not happen

- **WHEN** `restore-stage` fails before setting `restored_sha` or is skipped
- **THEN** `record-restore` does not record anything

### Requirement: Pact jobs run only trusted code and inputs

CI SHALL NOT use the `pull_request_target` trigger. No pact-related `run:` script SHALL contain a `${{ }}` expression; values reach scripts through `env:`. Before calling `gh api`, `restore-stage` SHALL check that the restored tag matches `vX.Y.Z`, and SHALL check that the returned sha is 40 hexadecimal characters.

#### Scenario: No pull_request_target trigger

- **WHEN** the `on:` triggers of `ci.yml` are read
- **THEN** `pull_request_target` is not among them

#### Scenario: No expressions in pact run scripts

- **WHEN** the `run:` scripts of `contract`, `contract-publish`, the can-i-deploy jobs, the record jobs and the `restored` step of `restore-stage` are read
- **THEN** none contains `${{`

#### Scenario: Restore tag and sha are validated

- **WHEN** the `restored` step receives a tag that does not match `^v[0-9]+\.[0-9]+\.[0-9]+$`, or `gh api` returns a sha that does not match `^[0-9a-f]{40}$`
- **THEN** the step exits non-zero before writing `restored_sha`, and `gh api` is not called for a bad tag

### Requirement: Pact jobs fail closed and limit token exposure

The `pactfoundation/pact-cli` image SHALL be pinned by `@sha256:` digest. A broker token SHALL be set only in the `env:` of the step that uses it. The can-i-deploy and record jobs SHALL NOT check out the repository. Pact-job checkouts SHALL use `persist-credentials: false`. No pact step SHALL use `set -x`, `continue-on-error` or `|| true`.

#### Scenario: pact-cli image pinned by digest

- **WHEN** any job references `pactfoundation/pact-cli`
- **THEN** the reference has the form `pactfoundation/pact-cli@sha256:<64 hex>`

#### Scenario: Token exposure is limited to the step that uses it

- **WHEN** the pact jobs are read
- **THEN** `PACT_BROKER_TOKEN` appears in no job-level or workflow-level `env:`, only in the `env:` of the step that runs verification or pact-cli; the can-i-deploy and record jobs have no `actions/checkout` step; every `actions/checkout` in `contract` and `contract-publish` sets `persist-credentials: false`; and no pact `run:` script contains `set -x`

#### Scenario: No pact step ignores failure

- **WHEN** the steps of the pact jobs are read
- **THEN** none sets `continue-on-error` and no `run:` script contains `|| true`

### Requirement: Pact verification uses only safe endpoints

The verifier's provider-setup and proxy servers SHALL listen only on a loopback address, unless design.md records that pact-ruby cannot bind them. `PACT_BROKER_BASE_URL` SHALL use `https://`; an `http://` URL is accepted only for a loopback host.

#### Scenario: Verifier servers bind to loopback

- **WHEN** provider verification starts its provider-setup and proxy servers
- **THEN** each listens only on `127.0.0.1` or `::1`, or design.md S10 records the pact-ruby limitation and the example is marked pending with that reason

#### Scenario: Broker URL must use HTTPS

- **WHEN** `PACT_BROKER_BASE_URL` is `http://` with a non-loopback host
- **THEN** verification and the CD pact jobs refuse to run before contacting the broker, while `https://` URLs and `http://` loopback URLs are accepted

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

### Requirement: Local pact verification starts on three distinct free ports
Local Pact provider verification SHALL use three distinct free ports for the provider setup server, `http_port` and `pact_proxy_port`. When startup fails with `Errno::EADDRINUSE`, it SHALL retry with newly chosen ports, for at most 3 attempts in total. Any other error SHALL NOT be retried.

#### Scenario: The three ports are distinct
- **WHEN** the local verification options are built, with a port picker that would return the same port twice in a row
- **THEN** the provider setup server, `http_port` and `pact_proxy_port` are three different ports

#### Scenario: A port in use is retried
- **WHEN** startup raises `Errno::EADDRINUSE` on the first attempt and succeeds on the second
- **THEN** verification runs on the second attempt with a new set of three distinct ports, and the example passes

#### Scenario: Startup gives up after three attempts
- **WHEN** startup raises `Errno::EADDRINUSE` on every attempt
- **THEN** it makes exactly 3 attempts and then raises `Errno::EADDRINUSE`, so the Functional Test fails and does not hang

#### Scenario: Other startup errors are not retried
- **WHEN** startup raises an error other than `Errno::EADDRINUSE`
- **THEN** it makes exactly 1 attempt and raises that error
