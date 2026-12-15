## MODIFIED Requirements

### Requirement: Release tag is validated and resolved before any deployment
The pipeline SHALL accept a release only when the dispatched tag is exactly
`vX.Y.Z` (digits only), SHALL resolve the commit that tag points to, and SHALL
do both before anything is deployed.

#### Scenario: Valid tag resolves to its commit
- **WHEN** a `deploy-release` event carries the tag `v0.5.21`
- **THEN** the pipeline outputs that tag and the 40-character sha of the tagged commit before the stage deployment starts

#### Scenario: Malformed tag stops the run
- **WHEN** a `deploy-release` event carries a tag that is not `vX.Y.Z`, such as `v1.2`, `main` or `v1.2.3; echo x`
- **THEN** the pipeline fails at the resolve step and no deployment, gate or announcement runs

#### Scenario: Hostile tag text is not echoed
- **WHEN** a `deploy-release` event carries a tag containing a line break or workflow-command text such as `v1.2.3` followed by a new line and `::error::x`
- **THEN** the run fails at the resolve step and no part of the tag appears in the log as a workflow command

### Requirement: Dev deployment is gated by the acceptance suite
The pipeline SHALL run the acceptance suite's gate for channel `http` against
environment `stage` after a successful stage deployment. The gate SHALL test the
stage base URL from the suite's committed configuration and SHALL NOT be given
a URL by this pipeline.

#### Scenario: Gate runs after a successful dev deployment
- **WHEN** the stage deployment and its smoke checks succeed for tag `v0.5.21` at commit `abc1234`
- **THEN** the gate runs for channel `http`, environment `stage`, with candidate version `v0.5.21` and candidate sha `abc1234`

#### Scenario: Gate target is not supplied by the pipeline
- **WHEN** the gate is invoked
- **THEN** the pipeline passes no URL or host to it, and the target is the stage base URL in the acceptance suite's committed configuration

### Requirement: A failed gate restores dev to the last recorded release
The pipeline SHALL, when stage deployed successfully and the gate, the `k6` job or the `zap` job
failed, redeploy to stage the http version the stage ledger last recorded, using
that release's checksum-verified artifact, run the smoke checks, and mark the
run failed.

#### Scenario: Dev is restored after a gate failure
- **WHEN** the stage deployment succeeded, the gate failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the stage stack, and runs the smoke checks

#### Scenario: Dev is restored after an SLO load test failure
- **WHEN** the stage deployment succeeded, the gate passed, the `k6` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the stage stack, and runs the smoke checks

#### Scenario: Dev is restored after a ZAP scan failure
- **WHEN** the stage deployment succeeded, the gate and the `k6` job passed, the `zap` job failed, and the stage ledger records http version `v0.5.20`
- **THEN** the pipeline downloads the `v0.5.20` tarball and checksum, verifies the checksum, deploys it to the stage stack, and runs the smoke checks

#### Scenario: Restored run is still marked failed
- **WHEN** stage has been restored and its smoke checks pass
- **THEN** the restore job ends failed so the run is red

#### Scenario: Restore does not run for other outcomes
- **WHEN** the stage deployment failed, or the gate, the `k6` job and the `zap` job all passed, or none of them failed (for example all were cancelled or skipped)
- **THEN** the restore job does not run

#### Scenario: Corrupt artifact is not deployed
- **WHEN** the restore artifact's checksum does not match
- **THEN** nothing is deployed and the job fails
