# Spec Delta

## ADDED Requirements

### Requirement: A failed advisory database update is reported
When `bundle exec bundle-audit update` fails, `bin/security-scan` SHALL say so. With `STRICT=1` it SHALL print `FAIL: advisory DB update failed`, count a failure and exit 1. Without `STRICT=1` it SHALL print `WARN: advisory DB update failed; results may be stale` and continue. In both cases `bundle-audit check` still runs.

#### Scenario: Update failure under STRICT fails the scan
- **WHEN** `bin/security-scan` runs with `STRICT=1` and `bundle exec bundle-audit update` exits non-zero, while `bundle-audit check`, cfn-lint and checkov pass
- **THEN** the output contains `FAIL: advisory DB update failed`, does not contain `WARN: advisory DB update failed`, and the script exits 1

#### Scenario: Update failure without STRICT warns and continues
- **WHEN** `bin/security-scan` runs without `STRICT` and `bundle exec bundle-audit update` exits non-zero, while `bundle-audit check`, cfn-lint and checkov pass
- **THEN** the output contains `WARN: advisory DB update failed; results may be stale`, does not contain `FAIL: advisory DB update failed`, `bundle-audit check` still runs, and the script exits 0
