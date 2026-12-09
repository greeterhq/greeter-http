# Proposal

## Why

The ZAP API scan of the dev stack (add-dast-zap, release v0.5.28) reports three
Low findings on `POST /greetings` (201): 10021 X-Content-Type-Options Header
Missing, 10035 Strict-Transport-Security Header Not Set and 90004
Cross-Origin-Resource-Policy Header Missing or Invalid. They are below the gate's
Medium threshold, so they are not accepted risks; the add-dast-zap design records
them as a follow-up to set these response headers.

## What Changes

- Every response the function produces carries three fixed headers:
  `X-Content-Type-Options: nosniff`,
  `Strict-Transport-Security: max-age=31536000; includeSubDomains` and
  `Cross-Origin-Resource-Policy: same-origin`.
- New Rack adapter `GreeterHttp::Adapters::SecurityHeaders`
  (`lib/greeter_http/adapters/security_headers.rb`), following
  `Adapters::VersionHeaders`: the values are constants the request cannot
  influence, and any value the wrapped app set for these headers, in any letter
  case, is replaced.
- `GreeterHttp::App.build` wraps the app in it, outside `VersionHeaders`
  (design.md, "Where it sits").
- New capability `security-headers` with its own spec. `version-headers` is not
  changed.
- A hand-written `spec/adapters/security_headers_spec.rb` with one tagged example
  per scenario, and the new headings added to the slug table in
  `spec/tooling/slug_spec.rb`.
- `openapi.yaml` and the Pact provider verification need no change (design.md,
  "OpenAPI and Pact").
- README: a short section next to the version-headers one.

## Non-goals

- No version bump and no release. The owner does both after merge.
- No API Gateway configuration, and no change to responses API Gateway generates
  without invoking the function.
- No Content-Security-Policy.
- No change to `openapi.yaml`, `infra/template.yaml`, the HTTP contract, status
  codes or bodies, or to the `version-headers` capability.
- No header values taken from configuration, environment or request input.
- Repos touched: greeter-http only. greeter-core is not affected; nothing in
  `Greeter::Core` is read, reopened or changed.

## Capabilities

### New Capabilities
- `security-headers`: every response carries `X-Content-Type-Options`,
  `Strict-Transport-Security` and `Cross-Origin-Resource-Policy` with fixed
  values, on success, rejection and error paths. Flat path, as the other
  capabilities here.

### Modified Capabilities

None.

## Impact

- New: `lib/greeter_http/adapters/security_headers.rb`,
  `spec/adapters/security_headers_spec.rb`.
- Edited: `lib/greeter_http/app.rb` (wiring and its comment), `README.md`,
  `spec/tooling/slug_spec.rb` (slug table),
  `spec/composition/telemetry_composition_spec.rb` (one line that walks the
  wrapper chain to the Rack app; design.md, "Tests"). `.talismanrc` checksums for edited
  files that have an entry.
- Responses gain three headers, so clients and the ZAP dev scan see them after the
  owner releases. No runtime dependency, IAM or infrastructure change.
