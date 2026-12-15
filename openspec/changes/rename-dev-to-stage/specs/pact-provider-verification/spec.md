## MODIFIED Requirements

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
