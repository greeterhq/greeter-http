## MODIFIED Requirements

### Requirement: A failed gate stops promotion to prod
The pipeline SHALL NOT deploy to prod, SHALL NOT request prod approval, and
SHALL NOT announce the release when the gate fails or when the `k6` SLO load
test fails. The `k6` job runs after the gate and before the prod jobs.

#### Scenario: Gate failure blocks prod
- **WHEN** the gate fails against stage
- **THEN** the prod deployment job does not run, no approval is requested for the prod environment, and no `channel-released` event is sent

#### Scenario: Gate success allows prod approval
- **WHEN** the gate passes against stage and the `k6` job passes
- **THEN** the prod deployment job is eligible to run and requests approval from the prod environment

#### Scenario: SLO load test failure blocks prod
- **WHEN** the gate passes and the `k6` job fails
- **THEN** the prod deployment job does not run, no approval is requested for the prod environment, and no `channel-released` event is sent

### Requirement: A failed gate restores dev to the last recorded release
The pipeline SHALL, when dev deployed successfully and the gate or the `k6` job
failed, redeploy to dev the http version the stage ledger last recorded, using
that release's checksum-verified artifact, run the smoke checks, and mark the
run failed.

#### Scenario: Dev is restored after a gate failure
- **WHEN** the dev deployment succeeded, the gate failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the dev stack, and runs the smoke checks

#### Scenario: Dev is restored after an SLO load test failure
- **WHEN** the dev deployment succeeded, the gate passed, the `k6` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the dev stack, and runs the smoke checks

#### Scenario: Restored run is still marked failed
- **WHEN** dev has been restored and its smoke checks pass
- **THEN** the restore job ends failed so the run is red

#### Scenario: Restore does not run for other outcomes
- **WHEN** the dev deployment failed, or the gate and the `k6` job both passed, or neither of them failed (for example both were cancelled or skipped)
- **THEN** the restore job does not run

#### Scenario: Corrupt artifact is not deployed
- **WHEN** the restore artifact's checksum does not match
- **THEN** nothing is deployed and the job fails

### Requirement: Deployed releases are announced to the acceptance ledgers
The pipeline SHALL send `channel-released` to the acceptance repository with
channel `http`, the release tag, its commit sha and the environment, once for
stage after the gate and the `k6` job pass and once for prod after the prod
smoke passes.

#### Scenario: Stage is announced after the gate passes
- **WHEN** the gate and the `k6` job pass for tag `v0.5.21` at commit `abc1234`
- **THEN** `channel-released` is sent with channel `http`, version `v0.5.21`, sha `abc1234` and environment `stage`

#### Scenario: Prod is announced after the prod smoke passes
- **WHEN** the prod deployment and its smoke checks succeed
- **THEN** `channel-released` is sent with channel `http`, the same version and sha, and environment `prod`

#### Scenario: Nothing is announced for a failed stage or prod
- **WHEN** the gate fails, or the `k6` job fails, or the prod deployment or its smoke fails
- **THEN** no `channel-released` event is sent for that environment
