# Spec Delta

## MODIFIED Requirements

### Requirement: The runbook explains a policy denial

`docs/runbooks/adopt-terraform.md` SHALL have a section "Policy on pull
request" that explains how to read a denial line `policy: <rule-id>: <address>`,
how to fix each of the ten rules, that the policies come from `main`, so
a pull request's own change to `policy/` applies only after it merges, and what
`policy: error` means.

#### Scenario: The section says how to read a denial

- **WHEN** the section "Policy on pull request" is read
- **THEN** the heading appears exactly once, the text says that a denial appears in the job summary of the plan check and as a `policy:` line in the plan comment, that its form is `policy: <rule-id>: <address>`, that it holds no value, and that the reader finds the value in the Terraform configuration or in a local plan the user runs

#### Scenario: Every rule has a fix

- **WHEN** the section is read for each of the ten rule ids `dynamodb-deletion-protection`, `dynamodb-point-in-time-recovery`, `dynamodb-sse-enabled`, `kms-key-rotation`, `log-group-retention`, `log-group-kms-key`, `iam-wildcard-resource`, `iam-not-action-or-resource`, `iam-admin-managed-policy` and `iam-broad-resource`
- **THEN** each rule id appears in the section with one sentence that says what to change to fix it, and the section names `iam-wildcard-resource` with the allowlist in `policy/plan/iam.rego` as the place to read the allowed actions

#### Scenario: The section says the policies come from main

- **WHEN** the section is read
- **THEN** it says the policies are read from the base commit of the pull request, that a change to `policy/` is not used for the plan of the pull request that makes it, that a pull request that changes only `policy/` runs no plan, and that `conftest verify` in the `Terraform` job tests such a change

#### Scenario: The section holds no email address, secret or token

- **WHEN** the section is read
- **THEN** it holds no `@`, no `ghp_`, `github_pat_` or `AKIA` string and no 12-digit account id

#### Scenario: The section says what policy: error means

- **WHEN** the section is read for the sentence about `policy: error`
- **THEN** the sentence says the check could not run or left no valid result, says to re-run the check once and then tell the maintainer of this repository, and neither it nor the section says that conftest did not run on the runner
