# Spec Delta

## MODIFIED Requirements

### Requirement: A failed gate restores dev to the last recorded release
The pipeline SHALL, when dev deployed successfully and the gate, the `k6` job or the `zap` job
failed, redeploy to dev the http version the stage ledger last recorded, using
that release's checksum-verified artifact, run the smoke checks, and mark the
run failed.

#### Scenario: Dev is restored after a gate failure
- **WHEN** the dev deployment succeeded, the gate failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the dev stack, and runs the smoke checks

#### Scenario: Dev is restored after an SLO load test failure
- **WHEN** the dev deployment succeeded, the gate passed, the `k6` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the dev stack, and runs the smoke checks

#### Scenario: Dev is restored after a ZAP scan failure
- **WHEN** the dev deployment succeeded, the gate and the `k6` job passed, the `zap` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the dev stack, and runs the smoke checks

#### Scenario: Restored run is still marked failed
- **WHEN** dev has been restored and its smoke checks pass
- **THEN** the restore job ends failed so the run is red

#### Scenario: Restore does not run for other outcomes
- **WHEN** the dev deployment failed, or the gate, the `k6` job and the `zap` job all passed, or none of them failed (for example all were cancelled or skipped)
- **THEN** the restore job does not run

#### Scenario: Corrupt artifact is not deployed
- **WHEN** the restore artifact's checksum does not match
- **THEN** nothing is deployed and the job fails
