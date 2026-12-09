# Design

## Context

See proposal.md for why. Read, not edited: `lib/greeter_http/adapters/version_headers.rb`,
`lib/greeter_http/adapters/rack_app.rb`, `lib/greeter_http/adapters/lambda_handler.rb`,
`lib/greeter_http/app.rb`, `spec/adapters/version_headers_spec.rb`,
`spec/support/openapi_contract.rb`, `spec/support/greeter_pact.rb`,
`spec/composition/telemetry_composition_spec.rb`, `spec/tooling/slug_spec.rb`,
`openapi.yaml`, `.kiro/steering/security-review.md` and the add-dast-zap design.

Observed today:
- `App.build` returns `VersionHeaders.new(app: rack_app)`, commented as the
  outermost wrapper. `VersionHeaders` copies the headers, drops any key whose
  lower-cased name is one of its own, then merges its fixed values. Its keys are
  lower case (Rack 3). It does not rescue exceptions from the wrapped app.
- `RackApp` maps every expected rejection (400, 409, 413, 422), storage errors
  (503 with `retry-after`) and unexpected errors (500 `internal_error`) to a
  response itself, and answers 404 for any other route. So all of those pass back
  through any wrapper as a normal `[status, headers, body]`.
- `LambdaHandler` turns the Rack headers into the Lambda `headers` map with
  `stringify`, so a Rack response with the same header under two letter cases would
  send both keys to API Gateway. That is why replacement must remove case variants.
- The wrapper chain is read in one existing example:
  `telemetry_composition_spec.rb` calls the unwrapped `build` and reads
  `app.app.telemetry`, which assumes `VersionHeaders` is the only wrapper.

## Goals / Non-Goals

**Goals:**
- The three headers on every response the Rack app produces, with the exact values
  in the brief, and only once each.
- The same adapter shape as `VersionHeaders`, so a reader of one understands the other.

**Non-Goals:**
- No configuration of the values, and no constructor argument for them. Unlike
  `VersionHeaders`, whose values come from two constants that a spec injects, these
  three are literals; `SecurityHeaders.new(app:)` is the whole interface.
- No handling of exceptions that escape `RackApp` (see Risks).
- No change to `VersionHeaders` or the `version-headers` spec.

## Decisions

### The adapter
`GreeterHttp::Adapters::SecurityHeaders`, in
`lib/greeter_http/adapters/security_headers.rb`, `frozen_string_literal`, one
collaborator `app:` injected by keyword, with an `attr_reader :app` as
`VersionHeaders` has (the composition spec walks the chain through it).

- `HEADERS` is a frozen hash of three frozen lower-case names to frozen values:
  `x-content-type-options` => `nosniff`,
  `strict-transport-security` => `max-age=31536000; includeSubDomains`,
  `cross-origin-resource-policy` => `same-origin`.
- `call(env)` runs the wrapped app, then returns `[status, stamp(headers), body]`.
  `env` is passed through and never read, so the request cannot influence a value.
- `stamp` copies the headers, skipping any key whose `to_s.downcase` is in `HEADERS`,
  then merges `HEADERS`. This is the `VersionHeaders#stamp` logic, which is the
  behavior the brief asks for ("any letter case is replaced"). It is not extracted
  into a shared helper: two adapters of eight lines do not justify a new module,
  and `VersionHeaders` is out of scope.
- Rack 3 requires lower-case response header names, so the keys are lower case. The
  scenarios compare case-insensitively where a client would.

Alternative: one middleware for both sets of headers. Rejected: `version-headers`
must not change, and the two sets differ in why they exist and who may change them.

### Where it sits
```
SecurityHeaders  ->  VersionHeaders  ->  RackApp
(outermost)
```
`SecurityHeaders` is outermost: `App.build` returns
`Adapters::SecurityHeaders.new(app: Adapters::VersionHeaders.new(app: rack_app))`.
- The header sets are disjoint, so the order changes no value. The choice is about
  guarantee: the outermost wrapper touches the response last, so nothing added
  later or deeper (a future middleware, or `VersionHeaders` itself) can change these
  three headers.
- Both wrappers are in the composition root, so `app.rb` stays the only place that
  names them. The comment above them is updated: `VersionHeaders` is no longer
  "outermost", and the new comment says why `SecurityHeaders` is.
- `OpenapiContract::Build` prepends a wrapper around `App.build`'s result in tests,
  so every composed app in RSpec and Cucumber still has its responses validated.

Alternative: inside `VersionHeaders`. Rejected: it has no advantage, and it would
put the version wrapper outside the security guarantee.

### Every error path
`RackApp` returns a response for 400, 409, 413, 422, 503, 500 and 404, so the
wrapper sees all of them. The 413 example uses a body over the 8 KiB cap, the 500
example makes the counter raise `RuntimeError`, and the 503 example makes it raise
`Aws::DynamoDB::Errors::ServiceError`, the same stubs `version_headers_spec.rb`
uses. The 404 example sends `GET /nope`, a path `RackApp` does not route.

### OpenAPI and Pact
- **`openapi.yaml`: no change.** Response validation runs through `openapi_first`
  4.5.1 (`spec/support/openapi_contract.rb`). Its `Validators::ResponseHeaders` loops
  over the headers the description declares and validates those; it does not look at
  headers the description does not declare, so an extra header cannot fail a
  response. The three new headers are not declared, so the description does not need
  them for validation to pass. Documenting them would be a contract change (and a
  version bump) that the brief rules out; "Change `openapi.yaml` only if validation
  requires it" is not met. Task 3.1 confirms this by running the full suite, where
  every composed response is validated.
- **Pact provider verification: no change.** `GreeterPact::Provider` builds the app
  with `GreeterHttp::App.build`, so the headers are present on the provider side.
  The committed pact fixtures declare only `Content-Type` in `response.headers`,
  and Pact checks the headers a consumer declares and allows extra provider
  headers. Task 3.2 confirms it with `spec/pact/consumers/local_verification_spec.rb`.
  The broker pacts from greeter-acceptance are checked in CI after merge; they are
  not available here.
- No `info.version` change, so `OpenapiContract.check_version` is unaffected.

### Tests
One new file, `spec/adapters/security_headers_spec.rb`, with one example per
scenario, tagged `requirement:` and `scenario:` with the slugs below, in the style of
`version_headers_spec.rb` (the composed app for the nine response scenarios).
- The inner-app example calls `SecurityHeaders.new(app: inner).call(env)` and
  inspects the raw header hash returned, not a `Rack::MockResponse`. The mock
  response normalises keys to lower case and would hide a duplicate that differs
  only in case. The inner app returns mixed-case keys, for example
  `'X-Content-Type-Options' => 'sniff'` and `'Strict-TRANSPORT-Security' => 'max-age=0'`.
  The example expects each of the three names exactly once in `headers.keys.map(&:downcase)`,
  with the fixed value, and the inner app's other header unchanged.
- Red means NameError for `SecurityHeaders` in that example, and expectation
  failures (header is nil) in the composed-app examples.
- `spec/tooling/slug_spec.rb` gets every new heading in its hand-written table, with
  the slug written by hand, not computed.
- `spec/composition/telemetry_composition_spec.rb` line 31 reads
  `app.app.telemetry`, which assumes one wrapper. It is changed to unwrap `.app`
  until it reaches an `Adapters::RackApp` instance, then read that instance's
  `telemetry`. The depth is not hardcoded (no `app.app.app.telemetry`), and
  `SecurityHeaders` gets no `telemetry` reader. If an object in the chain is not a
  `RackApp` and does not respond to `app`, the example fails with a message naming
  that object's class, instead of a bare `NoMethodError`. The comment above the
  example is updated to say the chain is walked. Nothing else in that example
  changes: its tags and its assertion (the default build uses the in-memory
  telemetry) stay. This depends on `SecurityHeaders` having `attr_reader :app`, as
  `VersionHeaders` has. Because the walk works for any depth, the example is green
  both before and after the wrapper exists, so it is not one of the red examples.

Slugs (rule in `testing-discipline`):

| Requirement slug | Scenario slugs |
|---|---|
| `successful-greetings-carry-security-headers` | `created-greeting-carries-all-three-headers`, `replayed-greeting-carries-all-three-headers` |
| `rejected-requests-carry-security-headers` | `malformed-or-missing-key-request-carries-all-three-headers`, `key-reuse-carries-all-three-headers`, `oversized-body-carries-all-three-headers`, `invalid-name-carries-all-three-headers`, `unrouted-path-carries-all-three-headers` |
| `storage-failures-carry-security-headers` | `storage-unavailable-carries-all-three-headers` |
| `unexpected-errors-carry-security-headers` | `unexpected-exception-carries-all-three-headers` |
| `security-header-values-are-fixed-by-the-build` | `inner-application-value-is-replaced-without-a-duplicate` |

### TDD order and the guard
Group 1 (red) is the only group that edits `spec/`; the owner opens the guard before
it. Group 2 (implementation) edits `lib/`, `README.md` and `.talismanrc` with the guard
closed. The agent never runs `tests-open` or `tests-close` and never touches
`tmp/allow-test-edits`, and does not commit.

## Security review

Run per `.kiro/steering/security-review.md`, before any change. Scope: the adapter
and its wiring. Source read: `rack_app.rb`, `lambda_handler.rb`,
`version_headers.rb`, `app.rb`, `infra/template.yaml` was not changed and not
re-audited.

| Area | Finding | Result |
|---|---|---|
| API1/BOLA | The change adds no object access and no identifier. | No finding |
| API2 Broken authentication | No auth added or removed. The API is unauthenticated by design today. | No finding (unchanged) |
| API3 Property-level exposure | Three constant headers carry no data. | No finding |
| API4 Resource consumption | One hash copy per response. The 8 KiB body cap stays in `RackApp`. | No finding |
| API5 Function-level authorization | None added. | No finding |
| API7 Misconfiguration | This change fixes it: 10021, 10035, 90004. Remaining after it: no CSP (out of scope, and an API returning JSON). | Improves; CSP deferred |
| API8/9 Inventory, unsafe consumption | No new route, no new upstream. | No finding |
| Input reflection | The wrapper never reads `env`; the values are literals. Header-injection through a request value is not possible. The body reflection guard in `RackApp` is unchanged. | No finding |
| Header injection / duplicates | A wrapped app value in any case is removed before ours is added, so a response never carries a conflicting or duplicate header, including through `LambdaHandler#stringify`. Covered by the inner-app scenario. | Mitigated by design |
| Error leakage | Error bodies are unchanged and still static. The headers add no detail. | No finding |
| Log injection | No logging added; the wrapper logs nothing and touches no request field. Guest names stay SHA-256 hashed in `RackApp`. | No finding |
| IAM scope | No IAM, template or permission change. | No finding |
| Dependency confusion on greeter-core | No gem added or changed; `Gemfile` and `Gemfile.lock` untouched; `Greeter::Core` is not read or reopened. | No finding |
| HSTS scope | `includeSubDomains` with a one-year `max-age` makes a browser that saw the header on one host require HTTPS on every subdomain of it. The deployed host is the AWS-owned `execute-api` hostname (add-dast-zap report), whose parent domain we do not control, so this affects no sibling service of ours. With a future custom domain the parent domain's subdomains would be affected. No `preload`, which is what the brief gives. Browsers ignore the header over plain HTTP, so local `http://localhost` is unaffected. | Accepted; revisit when a custom domain is added |
| CORP `same-origin` | Blocks no-cors cross-origin loads (for example a cross-origin `<img>` or `<script>` of a response). The API sets no CORS headers (`spec/security/http_security_spec.rb`), so no cross-origin browser client is supported today. A future browser client would use CORS, which CORP does not block, but would need its own review. | Accepted |
| Responses outside the Rack app | API Gateway's own errors (for example a throttled or unrouted request that never reaches Lambda), and a Lambda crash that returns no response, do not carry the headers. Out of scope in the brief; same limit as `version-headers`. | Recorded |

Wave 1 additions: no new tooling or traffic to a deployed stage, no new token or
secret, no telemetry change, no third-party action, and no event payload used. The
owner's post-release ZAP scan already sends `X-Greeter-Synthetic: true` and targets
dev only. Nothing in this change sends traffic.

Result: no blocking finding, and no change to the scope.

## Risks / Trade-offs

- [An exception raised outside `RackApp`'s own mapping (for example from the
  telemetry flush in `LambdaHandler`) leaves no response to stamp] → Same limit as
  `VersionHeaders`; the Lambda runtime and API Gateway answer for it. Listed in the
  security review. Not addressed here.
- [HSTS `includeSubDomains` is hard to undo once browsers cache it] → Applies to the
  `execute-api` host only today (security review). Revisit before a custom domain.
- [A fourth header added later is easy to forget in one of two wrappers] → The two
  adapters have separate specs and separate capabilities; adding a header is one
  line plus one scenario.
- [The README and the `version-headers` spec say API Gateway-generated responses
  lack the headers] → The new README section says the same.

## Migration Plan

Merge. The owner bumps the version and releases (out of scope). After the release
the dev ZAP scan should no longer list 10021, 10035 or 90004; the owner checks the
`zap-dev` report. Rollback: revert the commit; the headers disappear and nothing
else depends on them.
