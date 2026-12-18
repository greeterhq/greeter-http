# Spec Delta

## MODIFIED Requirements

### Requirement: A failed gate restores dev to the last recorded release
The pipeline SHALL, when stage deployed successfully and the gate, the `k6` job or the `zap` job
failed, redeploy to stage the http version the stage ledger last recorded, using
that release's checksum-verified artifact (its zip, or the tarball of an older
release), applied with Terraform with the root at the failed release's commit,
run the smoke checks, and mark the run failed.

#### Scenario: Dev is restored after a gate failure
- **WHEN** the stage deployment succeeded, the gate failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline packages `v0.5.20` with `bin/package-lambda`, which verifies its checksum, plans the root checked out at the failed release's commit with that zip, `release_tag` `v0.5.20` and `root_ref` the failed release's commit, gates the plan in release mode, applies it to stage, and runs the smoke checks

#### Scenario: Dev is restored after an SLO load test failure
- **WHEN** the stage deployment succeeded, the gate passed, the `k6` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline packages `v0.5.20` with `bin/package-lambda`, which verifies its checksum, plans the root checked out at the failed release's commit with that zip and `release_tag` `v0.5.20`, gates the plan in release mode, applies it to stage, and runs the smoke checks

#### Scenario: Dev is restored after a ZAP scan failure
- **WHEN** the stage deployment succeeded, the gate and the `k6` job passed, the `zap` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline packages `v0.5.20` with `bin/package-lambda`, which verifies its checksum, plans the root checked out at the failed release's commit with that zip and `release_tag` `v0.5.20`, gates the plan in release mode, applies it to stage, and runs the smoke checks

#### Scenario: Restored run is still marked failed
- **WHEN** stage has been restored and its smoke checks pass
- **THEN** the restore job ends failed so the run is red

#### Scenario: Restore does not run for other outcomes
- **WHEN** the stage deployment failed, or the gate, the `k6` job and the `zap` job all passed, or none of them failed (for example all were cancelled or skipped)
- **THEN** the restore job does not run

#### Scenario: Corrupt artifact is not deployed
- **WHEN** the restore artifact's checksum does not match
- **THEN** `bin/package-lambda` fails before any plan, nothing is applied, and the job fails
