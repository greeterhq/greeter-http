# Spec Delta

## MODIFIED Requirements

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
