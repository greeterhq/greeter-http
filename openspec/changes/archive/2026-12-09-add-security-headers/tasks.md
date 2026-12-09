# Tasks

Tests carry `requirement:` and `scenario:` metadata with the slugs in design.md, as in `spec/adapters/version_headers_spec.rb`. Never edit a test to make it pass; if one looks wrong, stop and say so.

- Group 1 is the only group that edits `spec/`. The owner opens the guard before it and closes it after it. The agent never runs `tests-open` or `tests-close`, never touches `tmp/allow-test-edits`, and answers no prompt on the owner's behalf.
- The agent never commits. The owner commits `test(add-security-headers): red`, then `feat(add-security-headers): ...`.
- greeter-core, `openapi.yaml`, `infra/`, `lib/greeter_http/version.rb` and `version-headers` are not touched. If a task seems to need more, stop.
- Shell output can be blank: write each command's output to a file under `tmp/` and read it back.

## 1. Red tests

- [x] 1.1 Write `spec/adapters/security_headers_spec.rb`: ten examples, one per scenario in `specs/security-headers/spec.md`, tagged with the slugs in design.md. Nine use `GreeterHttp::App.build` (201, 200 replay, 400 for malformed JSON and for a missing key, 409, 413 with a body over 8 KiB, 422, 404 for `GET /nope`, 503 with a counter stub raising `Aws::DynamoDB::Errors::ServiceError`, 500 with a stub raising `RuntimeError`) and assert the three exact values from the spec. The tenth builds `GreeterHttp::Adapters::SecurityHeaders.new(app: inner)` with an inner app returning mixed-case keys for all three names and one unrelated header, calls it with a Rack env, and asserts on the raw header hash: each name once case-insensitively, the fixed value, the unrelated header kept. Verify red: `bundle exec rspec spec/adapters/security_headers_spec.rb` fails the nine composed examples on an expectation (header nil) and the tenth with `NameError: uninitialized constant ...SecurityHeaders`, not a syntax error. Output saved under `tmp/`.
- [x] 1.2 `spec/composition/telemetry_composition_spec.rb`: in the example at line 31, replace `app.app.telemetry` with a walk that calls `.app` until it reaches a `GreeterHttp::Adapters::RackApp` instance, then reads that instance's `telemetry`. Do not hardcode the depth (no `app.app.app.telemetry`) and add no `telemetry` reader to `SecurityHeaders`. If an object in the chain is neither a `RackApp` nor responds to `app`, fail with a message naming its class (for example `raise "expected a wrapper with #app or a RackApp, got #{node.class}"`), not a bare `NoMethodError`. Update the comment above it to say the chain is walked. Nothing else in the example changes. Verify `git diff` shows only the walk and that comment, and that `bundle exec rspec spec/composition` is green now (chain `VersionHeaders` then `RackApp`) and again after 2.2 (chain `SecurityHeaders`, `VersionHeaders`, `RackApp`). It is not a red example.
- [x] 1.3 `spec/tooling/slug_spec.rb`: add the five requirement headings and ten scenario headings of `security-headers` to the hand-written heading-to-slug table, with each slug typed by hand (design.md table), not computed. Verify `bundle exec rspec spec/tooling/slug_spec.rb` is green on arrival, and that `grep -c` of the new slugs in the file is 15.
- [x] 1.4 Run `bundle exec rubocop` on the three spec files. Add a `.rubocop.yml` exclusion, with a comment, only for a cop a new file fails.
- [x] 1.5 Run `bundle exec rspec`. The failures are exactly the ten new examples in `security_headers_spec.rb` (nine composed-app examples on a nil header, and the inner-app example on `NameError`); the example from 1.2 and every other example are green. Save the output for the PR description. The owner closes the guard and commits the red step.

## 2. Implementation

Guard closed. No edits under `spec/` or `features/`.

- [x] 2.1 Create `lib/greeter_http/adapters/security_headers.rb` as in design.md: `frozen_string_literal`, keyword `app:`, `attr_reader :app`, frozen `HEADERS`, case-insensitive replacement, header comment in the style of `version_headers.rb` saying the request is never read. Verify the ten examples from 1.1 go green: `bundle exec rspec spec/adapters/security_headers_spec.rb`.
- [x] 2.2 `lib/greeter_http/app.rb`: add `require 'greeter_http/adapters/security_headers'` and make `build` return `Adapters::SecurityHeaders.new(app: Adapters::VersionHeaders.new(app: rack_app))`, with the comment updated as design.md says ("Where it sits"). Verify `bundle exec rspec spec/composition spec/architecture_spec.rb spec/adapters/security_headers_spec.rb spec/adapters/version_headers_spec.rb` is green, which also shows `version-headers` is unchanged.
- [x] 2.3 README: a short section after the version-headers one with the three headers and values, where they are added, that they are fixed, and that API Gateway's own responses do not carry them. Verify the documented command runs as written: start `bundle exec rackup` (or the command the README already uses), run `curl -i` against `POST /greetings` and `GET /nope`, save the output to `tmp/`, and check all three headers appear once on each.
- [x] 2.4 `.talismanrc`: recompute the checksum for each edited tracked file that has an entry (for example `README.md`, `lib/greeter_http/app.rb`, edited spec files), using the repo's usual way. Run `talisman --githook pre-commit` if installed and report that it scans staged changes only; otherwise say it was not run.

## 3. Verify and docs

- [x] 3.1 `bundle exec rspec` is green, including the trace check that every new scenario has exactly one tagged example and the OpenAPI response validation of every composed response. `git diff --stat -- openapi.yaml infra lib/greeter_http/version.rb openspec/specs/version-headers` is empty, which is the evidence that `openapi.yaml` needs no change.
- [x] 3.2 `bundle exec rspec spec/pact` is green (local fixture verification, no broker), which is the evidence that the Pact provider verification needs no change. Say that the broker pacts are verified in CI after merge.
- [x] 3.3 `bundle exec cucumber` is green (unchanged).
- [x] 3.4 `bundle exec rubocop` is clean.
- [x] 3.5 `sam validate --lint -t infra/template.yaml`; if `sam` is not found, report that and carry on.
- [x] 3.6 `openspec validate add-security-headers --strict --no-interactive` passes; after archive, `openspec validate --all --strict --no-interactive` passes with the written Purpose in the main spec.
- [x] 3.7 Owner check after the owner's release: the `zap-dev` report of the first dev scan no longer lists 10021, 10035 or 90004 on `POST /greetings`, and the `bin/zap-gate` result is still PASS.

## Workflow follow-up

- Version bump and release: the owner, after merge (out of scope).
- Archive after review. The delta has a `## Purpose`, so the main spec needs no placeholder.
- Later, if wanted: a review of `includeSubDomains` when a custom domain is added.
