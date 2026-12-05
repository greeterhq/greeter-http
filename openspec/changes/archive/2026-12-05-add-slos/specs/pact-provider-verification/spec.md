## MODIFIED Requirements

### Requirement: Broker gates deployment

The system SHALL run `pact-broker can-i-deploy --pacticipant greeter-http --version <sha from the resolve job>` in `can-i-deploy-stage` before deploying to dev (`--to-environment stage --retry-while-unknown 6 --retry-interval 10`) and in `can-i-deploy-prod` before deploying to prod (`--to-environment prod`). `deploy-dev` SHALL need `can-i-deploy-stage` and `deploy-prod` SHALL need `can-i-deploy-prod`. `can-i-deploy-prod` SHALL need the `gate` and `k6` jobs. When can-i-deploy says no, no deploy step SHALL run and no approval SHALL be requested.

#### Scenario: Stage can-i-deploy says no

- **WHEN** `can-i-deploy --to-environment stage` exits non-zero
- **THEN** `deploy-dev` is skipped, so "Deploy to dev" does not run, and no later deploy job runs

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

- **WHEN** the prod smoke fails and rollback runs
- **THEN** no deployment to `prod` is recorded

### Requirement: Broker records the restored dev version

`restore-dev` SHALL output `restored_sha`, the sha of the restored tag from `gh api repos/<repo>/commits/<tag>`, set before its final failing step. `record-restore` SHALL need `restore-dev`, run `if: always() && needs.restore-dev.outputs.restored_sha != ''`, and record `restored_sha` with `--environment stage`.

#### Scenario: Dev restored after a failed gate

- **WHEN** `restore-dev` redeploys the last good release, its smoke passes and it sets `restored_sha`, then fails the run
- **THEN** `record-restore` still runs and records `restored_sha` as deployed to `stage`

#### Scenario: Dev restored after a failed SLO load test

- **WHEN** the `k6` job fails, `restore-dev` redeploys the last good release, its smoke passes and it sets `restored_sha`, then fails the run
- **THEN** `record-restore` still runs and records `restored_sha` as deployed to `stage`

#### Scenario: Restore did not happen

- **WHEN** `restore-dev` fails before setting `restored_sha` or is skipped
- **THEN** `record-restore` does not record anything
