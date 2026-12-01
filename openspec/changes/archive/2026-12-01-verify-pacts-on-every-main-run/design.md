## Context

`ci.yml` has two Pact provider verification jobs, split by token privilege (add-pact-provider-verification):

- `contract`: `if: github.event_name != 'repository_dispatch' && !(github.event_name == 'push' && github.ref == 'refs/heads/main')`. Read-only `PACT_BROKER_READ_TOKEN`, no environment, `PACT_PUBLISH_VERIFICATION_RESULTS: "false"`.
- `contract-publish`: `if: github.event_name == 'push' && github.ref == 'refs/heads/main'`. `environment: pact-broker` (main-only branch policy), `PACT_BROKER_TOKEN`, `PACT_PUBLISH_VERIFICATION_RESULTS: "true"`.

Both run `bundle exec rspec -t pact spec/pact/consumers`. Pending pacts are enabled (`spec/support/greeter_pact.rb`), so a failing pending pact leaves the verifier's exit code at 0. The verifier prints the failures in a `Pending Failures:` block. Run 46309071802 (Contract Test (publish)) printed:

```
Pending Failures:
1) Verifying a pact between greeter-acceptance and greeter-http Given no greetings for ada - a new greeting for ada
    1.1) has a matching body
           $.greeted_at -> Expected '2026-11-29T20:54:29Z' to match '...'
2) Verifying a pact between greeter-acceptance and greeter-http Given ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b - a replay of the greeting for ada
    2.1) has a matching body
There were 2 non-fatal pact failures on pending pacts or interactions (see docs.pact.io/pending for more information)
```

The real output contains ANSI colour codes. `spec/workflows/pact_ci_spec.rb` checks both `if:` expressions as normalized strings.

## Goals / Non-Goals

**Goals:**
- A push to `main`, the scheduled run and a `workflow_dispatch` on `main` verify and publish.
- A failing pending pact shows as a warning annotation on the run, and the job still passes.

**Non-Goals:**
- No change to `cd.yml`, greeter-core, `lib/`, the cron, selectors or pending settings.
- Pending failures do not fail the job.

## Decisions

### D1. Job conditions

Define the main-run expression once and negate it for `contract`:

```yaml
contract-publish:
  if: github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'schedule' || github.event_name == 'workflow_dispatch')
contract:
  if: github.event_name != 'repository_dispatch' && !(github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'))
```

`pact_ci_spec.rb` compares these exact strings, normalized the same way as today. The events are listed explicitly instead of written as "not pull_request". A `pull_request` run never has `refs/heads/main` as its ref, and an explicit list keeps a future trigger out of the publishing job until someone adds it on purpose.

A scheduled run always runs on the default branch, so its `github.ref` is `refs/heads/main`. If the default branch is ever renamed, the scheduled run falls back to `contract`, which is safe.

Alternative considered: a separate job for schedule and dispatch. Rejected because it would add a third job to the token-scope allow-lists for no gain.

### D2. Environment and tokens are unchanged

`contract-publish` keeps `environment: pact-broker`. The environment's main-only deployment branch policy checks `github.ref`, which is `refs/heads/main` for all three events. No token, environment or publish flag moves, so `pact_token_scope_spec.rb` and the publishing examples stay as they are.

### D3. The verification step pipes into the filter

Both jobs' verification steps become:

```yaml
run: |
  set -o pipefail
  bundle exec rspec -t pact spec/pact/consumers 2>&1 | bin/pact-pending-warnings
```

The default `run` shell on ubuntu runners is `bash -e {0}`, without pipefail, so the script sets it. With pipefail, and the filter always exiting 0, the step's status is the verifier's. The script has no `${{ }}`, no `|| true` and no `continue-on-error`, so the existing trusted-input and fail-closed scenarios still hold. `2>&1` keeps the verifier's text in one stream whichever stream it writes to.

### D4. `bin/pact-pending-warnings`

A Ruby script with no dependencies outside the standard library, reading stdin:

1. It writes every input line to stdout unchanged, as it reads them, so the log looks the same as before.
2. For parsing, it strips ANSI sequences (`/\e\[[0-9;]*[A-Za-z]/`) from a copy of each line.
3. A line equal to `Pending Failures:` starts the block. The block ends at the `There were N non-fatal pact failures` line or at end of input.
4. Inside the block, an entry is a line matching `^\s*\d+\) Verifying a pact between (.+?) and (.+?)(?: Given (.+?))? - (.+)$`. The sub-items (`1.1) ...`) and mismatch lines are skipped.
5. After the input ends, it prints one line per entry: `::warning title=Pending pact failure::<consumer> -> <provider>: Given <state> - <description>`. When there is no state, it prints `<consumer> -> <provider>: <description>`.
6. It exits 0.

Escaping: the state and description come from the consumer's pact, which is data this repo does not control. In the annotation message, `%` becomes `%25`, CR becomes `%0D` and LF becomes `%0A`, following GitHub's workflow-command encoding. Each warning is one line. The passed-through log is printed inside a `stop-commands` block (Security considerations, SC1).

The warnings are printed after the input, not inline, so they come after the verifier's summary in the log.

### D5. Fixtures come from the real log

The pending-failures fixture is copied from run 46309071802's Contract Test (publish) job log (job 141491179743), using `gh api --allow-escape-sequences repos/greeterhq/greeter-http/actions/jobs/141491179743/logs`. `gh run view --log` cannot be used, because it replaces each ESC byte with a literal `^[`. The fixture keeps the verifier's real ANSI codes, with GitHub's timestamp prefix removed. It is lines 1037 to 1083 of that log: the broker pact's verifier output, from "Verifying a pact between" to the "non-fatal" summary. The rest of the step's output is left out because it holds HTTP wire debug lines (`Authorization: ***`, masked by GitHub), broker URLs and a raw gzip body. The clean fixture is the same output with the `Pending Failures:` block and the "non-fatal" line removed. Both live in `spec/fixtures/pact-verifier-output/`, not `spec/fixtures/pact/`, so the local verification specs never mistake them for pact files.

### D6. Tests

- `spec/bin/pact_pending_warnings_spec.rb` runs `bin/pact-pending-warnings` with `Open3` on the fixtures and on a small inline input containing `%`. It covers the scenarios of the ADDED requirement "Pending pact failures are reported as warnings": "Pending pact fails verification", "Clean verification has no warning", "Warning text is escaped", "Workflow commands in verifier output are ignored" (SC1) and "Unparseable verifier output still passes" (SC2). It also covers "Invalid UTF-8 is scrubbed and still reported", in its own example, separate from the parser-raises example. These examples are tagged `requirement: 'pending-pact-failures-are-reported-as-warnings'`. Before running the script, each example checks that `bin/pact-pending-warnings` is executable, so the red run fails on an expectation and not on `Errno::ENOENT`.
- `spec/workflows/pact_ci_spec.rb` covers the MODIFIED requirement "Contract jobs in CI", with examples tagged `requirement: 'contract-jobs-in-ci'`. It rewrites `contract-job-triggers` and `main-push-triggers-the-publishing-job` to the D1 strings. It adds `dispatch-on-main-triggers-the-publishing-job` and `scheduled-run-triggers-the-publishing-job`, which check that `on:` has `workflow_dispatch` and `schedule` and then compare the D1 strings. It also adds `verification-step-keeps-the-verifier-s-exit-code`. That example runs each job's verification `run:` script with `bash` from the repo root, with `PATH` prefixed by a temp dir holding a stub `bundle`. The stub cats the pending fixture and exits 0 in the first run, and exits 1 in the second.

The spec/ edits are approved by the maintainer and happen in the red commit before `ci.yml` changes, after the maintainer runs tests-open.

## Risks / Trade-offs

- [The verifier changes its pending output format] → The filter then prints no warnings, and the job behaves as it does today. The fixture test pins today's format, so a pact gem upgrade that changes it is caught only if the fixture is refreshed. Accepted for now.
- [GitHub shows at most 10 warning annotations per step] → Enough for today's two interactions. The full list stays in the log.
- [A dispatch and a push on the same `main` sha both publish] → The broker records two results for one provider version. If they differ, the latest result wins for `can-i-deploy`. This is harmless and expected.
- [The weekly run now uses the read/write token] → It runs only on `main`, inside the `pact-broker` environment, under the same step-scoped token rules as a push.

## Security considerations

Trust model: any party with write access to the Pact Broker can publish a pact as a consumer. Interaction descriptions, provider state names and the expected bodies all come from that pact, so they reach the verifier's log and `bin/pact-pending-warnings` as untrusted text. The code that runs in `contract-publish` is always the `main` checkout.

### SC1. Consumer text in the log can issue workflow commands (needs code)

The runner reads every stdout line of a step as a possible workflow command. The verifier prints consumer-controlled text, such as descriptions and expected and actual values in mismatch lines. A pact can therefore put a line such as `::error file=...::` or `::add-mask::`, or a fake `::warning`, into the log of `contract-publish`, the step that holds `PACT_BROKER_TOKEN`. This exposure exists today. This change puts the output through a script this repo owns, so it is now cheap to close.

Mitigation (scenario "Workflow commands in verifier output are ignored"): before passing input through, `bin/pact-pending-warnings` prints `::stop-commands::<token>`. `<token>` is `SecureRandom.hex(16)`, generated per run and never derived from the input. After the input ends, the script prints `::<token>::` from an `ensure` block, so commands resume even if parsing raises. Only then does it print its own warnings. The runner then ignores any workflow command in the verifier output, and only the script's escaped warnings become annotations.

### SC2. Untrusted bytes can crash the filter (needs code)

The output may contain invalid UTF-8, for example from a body in a mismatch line. Ruby raises `ArgumentError` when a regex runs on an invalid string. The script would then exit non-zero and stop reading, and with pipefail the job would fail. This fails closed, but it lets a pact author break provider CI through a pending pact, which is exactly what pending is meant to prevent. Failing on a crash would also break the promise that the script always exits 0.

Mitigation (scenario "Unparseable verifier output still passes"): read stdin in binary, pass the raw bytes through unchanged, and parse a `scrub`bed UTF-8 copy. Any `StandardError` during parsing is rescued. In that case the script keeps passing input through to the end, prints one fixed `::warning title=Pending pact failure::could not parse verifier output; see the log`, and exits 0. Exit-code fidelity still comes from pipefail and the verifier.

### SC3. Forged pending entries in mismatch text (accepted)

A mismatch value with an embedded newline can print a line that looks like `Pending Failures:`, an entry, or the `There were N non-fatal` line. Such a line can add extra warnings or end the block before the real entries. The forged warnings are escaped (D4) and are only annotations. Hidden warnings affect pending pacts only, which do not gate, and the full log stays readable. No code is needed.

### SC4. The read/write token is used on more events (no code)

`contract-publish`, and so `PACT_BROKER_TOKEN`, now also runs for `schedule` and `workflow_dispatch`. Both events run only on `refs/heads/main` (D1), so the code is always `main`'s. The `pact-broker` environment's main-only branch policy still applies. Only users with repository write access can dispatch, and a dispatch can only publish an honest result for `main`'s code. A dispatch on any other ref runs `contract` with the read-only token. The token stays in the verification step's `env:` only. The new `run:` script has no `${{ }}`, `|| true` or `set -x`, and the existing `pact_token_scope_spec.rb` scenarios keep enforcing that.

### SC5. Annotation escaping (covered)

The message part of the warning is escaped (`%`, CR, LF), and the `title` property is a fixed string, so consumer text never reaches a property. Covered by the scenario "Warning text is escaped" under "Pending pact failures are reported as warnings".

### SC6. `2>&1` and secrets (no code in this change)

Merging stderr into the pipe sends nothing new to the log, because both streams were already logged, and the script prints no environment values.

An earlier version of SC6 said the verifier runs at log level `warn`. That was wrong; see SC8, which fixes it in this change.

### SC8. Broker verification writes HTTP wire output and the Authorization header to a public log (needs code)

greeter-http is public, so its Actions logs are public. Run 46309071802's Contract Test (publish) log has DEBUG lines and Net::HTTP wire output from the broker proxy, including the forwarded `Authorization` header. GitHub masked the token as `***`, but only because it is a registered secret. On a developer machine the token is printed in clear.

Mechanism, verified against the installed gems:

- `GreeterPact.broker_opts` sets no `log_level`, so pact 2.1.2 uses `:info`. `log_level` only controls the FFI verifier's native logger.
- `broker_opts` passes no `logger:`. `PactConfig` then gives `PactBrokerProxyRunner` a nil logger, and the runner falls back to `Logger.new($stdout)` at DEBUG. The proxy's WEBrick server logs its `DEBUG -- : accept/close` lines through it.
- `PactBrokerProxy` hands that logger to rack-proxy 2.0.2, which calls `conn.set_debug_output(@logger)` whenever it has a logger. Net::HTTP writes the wire output with `Logger#<<`, which ignores the level.

So `log_level: :warn` alone does not stop the leak. `tmp/sc8_experiment.rb` built `broker_opts` with `log_level: :warn`, proxied one GET with a fake `Authorization` header to a loopback broker, and still captured 9 wire lines, 6 DEBUG lines and the fake bearer value in clear.

Fix, in `spec/support/greeter_pact.rb` (group 2, task 2.5):

- `broker_opts` sets `log_level: :warn`.
- `broker_opts` passes `logger:`, a `Logger` on `$stdout` at WARN whose `<<` discards its argument. `PactConfig` passes that logger to the broker proxy runner, to rack-proxy, to the provider setup server and to the verifier. No `set_debug_output` output can then reach stdout, and WARN, ERROR and FATAL messages still do.

Trade-off: rack-proxy also writes its own errors with `<<` ("backend request failed", "refused by backend_allowed?"), and those are dropped too. The proxy still returns 502 for them, so the verification fails with a broker error and is not silently skipped. Accepted.

Alternatives rejected:
- Patching or subclassing rack-proxy or pact. That would change gem behaviour and is fragile across upgrades.
- A logger that filters only wire-format lines. That depends on Net::HTTP's debug format.

Covered by the scenario "Broker verification runs at warn" under "Broker verification logs no HTTP wire output", in `spec/pact/consumers/broker_logging_spec.rb`. That example runs only with `-t pact`, like every spec under `spec/pact/`, so it runs in the `contract` and `contract-publish` jobs.

### SC7. Supply chain (no code)

The script uses only Ruby's standard library (`securerandom`), with no new gem or action. On pull requests, the PR's own copy of the script runs, but the PR's own code already runs in `contract` with the read-only token, so nothing changes there.

## Migration Plan

Merge to `main`. The push runs `contract-publish` as before. To confirm the new triggers, a maintainer runs `ci.yml` with `workflow_dispatch` on `main`. To roll back, revert the `ci.yml` commit. The script and its spec can stay.

## Open Questions

None.
