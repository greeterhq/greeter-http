# Spec Delta

## MODIFIED Requirements

### Requirement: CI fails on a known advisory
A CI job named "Security Test" SHALL run `bin/security-scan` with `STRICT=1`, which runs `bundle exec bundle-audit update` and then `bundle exec bundle-audit check` against the committed `Gemfile.lock`, and checkov. It SHALL run no cfn-lint. It SHALL fail when any gem in that lockfile has a known advisory, and the output SHALL name the gem, its version and the advisory. The job SHALL have no bypass.

#### Scenario: Advisory in the lockfile fails and is named
- **WHEN** bundler-audit checks a fixture `Gemfile.lock` that pins a gem version covered by an advisory in a fixture advisory database, with no network
- **THEN** it exits non-zero and its output names that gem, its version and the advisory id
- Maps to: `spec/security/advisory_scan_spec.rb`

#### Scenario: Security Test job audits the committed lockfile with no bypass
- **WHEN** `.github/workflows/ci.yml`, `bin/security-scan` and `git ls-files` are read
- **THEN** `Gemfile.lock` is tracked and `.bundler-audit.yml` is not, the job named "Security Test" runs `./bin/security-scan` with `STRICT` set to `"1"` and runs no `bundle update` or `bundle lock`, `bin/security-scan` runs `bundle exec bundle-audit update` before `bundle exec bundle-audit check`, neither file has `--ignore`, the job sets no `continue-on-error` on itself or any step, has no `if:`, and has no `${{` expression in any `run:` step, and neither the job nor `bin/security-scan` names `cfn-lint`
- Maps to: `spec/workflows/security_ci_spec.rb`

### Requirement: A failed advisory database update is reported
When `bundle exec bundle-audit update` fails, `bin/security-scan` SHALL say so. With `STRICT=1` it SHALL print `FAIL: advisory DB update failed`, count a failure and exit 1. Without `STRICT=1` it SHALL print `WARN: advisory DB update failed; results may be stale` and continue. In both cases `bundle-audit check` still runs.

#### Scenario: Update failure under STRICT fails the scan
- **WHEN** `bin/security-scan` runs with `STRICT=1` and `bundle exec bundle-audit update` exits non-zero, while `bundle-audit check` and checkov pass
- **THEN** the output contains `FAIL: advisory DB update failed`, does not contain `WARN: advisory DB update failed`, and the script exits 1

#### Scenario: Update failure without STRICT warns and continues
- **WHEN** `bin/security-scan` runs without `STRICT` and `bundle exec bundle-audit update` exits non-zero, while `bundle-audit check` and checkov pass
- **THEN** the output contains `WARN: advisory DB update failed; results may be stale`, does not contain `FAIL: advisory DB update failed`, `bundle-audit check` still runs, and the script exits 0

## ADDED Requirements

### Requirement: Every action is pinned to a commit SHA with no exceptions
Every `uses:` in `.github/workflows/*.yml` SHALL reference a full 40-character commit SHA followed by an exact `vX.Y.Z` tag in a comment, with no exception for an action that publishes only major tags, and the `lint` job SHALL fail when an action is referenced by tag only. Reusable workflows from `greeterhq/greeter-acceptance` are excluded from the SHA rule and SHALL stay on a suite tag `vX.Y.Z`.

#### Scenario: Tag-only action fails the pin check
- **WHEN** the pin check runs on a fixture workflow with `uses: actions/checkout@v5`
- **THEN** it exits non-zero and names the file, the line and the action
- Maps to: `spec/bin/check_action_pins_spec.rb`

#### Scenario: SHA without an exact tag comment fails the pin check
- **WHEN** the pin check runs on a fixture workflow whose action is pinned to a 40-character SHA but has no `# vX.Y.Z` comment, only a major tag comment such as `# v2`, or a SHA shorter than 40 characters
- **THEN** it exits non-zero and names the file, the line and the action, with the reason "SHA has no exact vX.Y.Z tag comment" for the major tag comment
- Maps to: `spec/bin/check_action_pins_spec.rb`

#### Scenario: Acceptance reusable workflows stay on a suite tag
- **WHEN** the pin check runs on fixture workflows that call a `greeterhq/greeter-acceptance` reusable workflow at `@v1.2.3`, at `@main`, and at a SHA
- **THEN** only the `@v1.2.3` one is accepted, and the other two are reported with file, line and action
- Maps to: `spec/bin/check_action_pins_spec.rb`

#### Scenario: Workflows in this repo pin every action
- **WHEN** the pin check runs on every file in `.github/workflows/`
- **THEN** it reports no problem, which includes `ci.yml`, `cd.yml`, `smoke-prod.yml` and `slo-report.yml`
- Maps to: `spec/workflows/security_ci_spec.rb`

#### Scenario: Lint job installs and runs pinact
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the `lint` job uses `actions/setup-go` with `go-version: stable`, then runs `go install github.com/suzuki-shunsuke/pinact/v5/cmd/pinact@v5.0.2` and appends `$(go env GOPATH)/bin` to `$GITHUB_PATH`, then runs `pinact run --fix=false --no-api -e '^greeterhq/greeter-acceptance/'`, in that order
- Maps to: `spec/workflows/security_ci_spec.rb`

## REMOVED Requirements

### Requirement: Every action is pinned to a commit SHA

**Reason**: The `aws-actions/setup-sam` major-tag exception goes with SAM
(issue #71): no workflow uses setup-sam, and `bin/check-action-pins` loses
`MAJOR_ONLY`. OpenSpec cannot drop the scenario "Major-only action accepts a
major tag comment" from a MODIFIED requirement, so the requirement is replaced.

**Migration**: Replaced by the ADDED requirement "Every action is pinned to a
commit SHA with no exceptions", which keeps the other five scenarios. The tests
tagged with the old requirement are retagged with the new one, and
`spec/fixtures/action_pins/major_only.yml` is deleted.
