# Proposal

## Why

Five open issues in CI and the spec suite (#72, #65, #70, #68 and cli #36) leave the `Functional Test` job able to hang or fail on a port race, keep the checkout token on disk, and bury real failures in warnings. The security scan also hides a failed advisory database update. They should be closed before the Wave 2 Terraform migration, so that migration starts from a quiet, bounded pipeline.

## What Changes

- `ci.yml` `functional` job (name "Functional Test") gets `timeout-minutes: 15` (#72).
- Every `actions/checkout` step in the `functional` job gets `persist-credentials: false` (#65).
- Local Pact provider verification uses three distinct free ports (provider setup server, `http_port`, `pact_proxy_port`) and retries startup up to 3 times on `Errno::EADDRINUSE` (#72).
- `bin/security-scan` reports a failed `bundle-audit update`: under `STRICT=1` it prints `FAIL: advisory DB update failed` and counts a failure (exit 1); otherwise it prints `WARN: advisory DB update failed; results may be stale` and continues (cli #36).
- Spec hygiene, tasks only, no requirements:
  - every spec that calls `GreeterHttp::App.build_handler` passes an `InMemoryTelemetry`, except `spec/composition/telemetry_composition_spec.rb`, which keeps the real OpenTelemetry adapter without exporting. A full `bundle exec rspec` prints no "telemetry export failed" line (#70).
  - the top-level `FIXTURES` constants in `spec/adapters/lambda_handler_spec.rb` and `spec/security/http_security_spec.rb` go away. A full run prints no "already initialized constant" warning (#68).

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `live-docs-traceability`: ADDED requirements for the `functional` job timeout and for `persist-credentials: false` on its checkouts (this capability already specifies the `functional` job).
- `pact-provider-verification`: ADDED requirement for three distinct free ports and the `EADDRINUSE` startup retry in local verification.
- `dependency-scanning`: ADDED requirement for how `bin/security-scan` reports a failed advisory database update.

## Non-goals

- No new capability, no MODIFIED or REMOVED requirement.
- No change under `lib/` or `infra/`, none to `cd.yml`, and no version bump.
- No change to the HTTP or CLI contract, and none to greeter-core. This change touches greeter-http only.
- No change to the Pact broker verification path, token scoping or the pact-pending-warnings script.

## Impact

- `.github/workflows/ci.yml` (`functional` job only), `bin/security-scan`.
- `spec/`: new examples for requirements 1, 2, 3 and 4; hygiene edits to `spec/support/greeter_pact.rb`, `spec/adapters/lambda_handler_spec.rb`, `spec/security/http_security_spec.rb`, `spec/tooling/openapi_contract_spec.rb` and `spec/composition/telemetry_composition_spec.rb`.
- Spec edits need the user to open the test guard (`tmp/allow-test-edits`) in their own terminal. The agent does not create or remove it.
