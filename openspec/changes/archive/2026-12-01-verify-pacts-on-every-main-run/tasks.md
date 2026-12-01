## 1. Red tests

Each example is tagged with RSpec metadata `requirement: '<slug>', scenario: '<slug>'`, following the existing workflow specs. **Every file in this group is under spec/. Stop and ask the maintainer to run tests-open before starting 1.1, and to run tests-close after 1.5.** Commit as `test(verify-pacts-on-every-main-run): red` before any change to `ci.yml` or `bin/`. Show each example red for the right reason. After this commit, do not edit spec/ to make anything pass.

- [x] 1.1 Stop for the maintainer's tests-open
- [x] 1.2 Create `spec/fixtures/pact-verifier-output/pending-failures.txt` from run 46309071802, job Contract Test (publish) (141491179743), with `gh api --allow-escape-sequences .../actions/jobs/141491179743/logs`. `gh run view --log` replaces ESC with a literal `^[`. Keep the broker verifier excerpt only (log lines 1037 to 1083, design D5), with its ANSI colour codes. Remove GitHub's timestamp prefix from each line. Check that it contains the two entries and the "There were 2 non-fatal pact failures" line. Create `clean.txt` next to it: the same output without the `Pending Failures:` block and the "non-fatal" line (design D5)
- [x] 1.3 Write `spec/bin/pact_pending_warnings_spec.rb`, one example per scenario. Each example first checks that `bin/pact-pending-warnings` is executable:
  - `@requirement-pending-pact-failures-are-reported-as-warnings @scenario-pending-pact-fails-verification`: on `pending-failures.txt`, the input passes through unchanged between the stop and resume lines, and stdout has exactly two `::warning` lines, naming "no greetings for ada" / "a new greeting for ada" and "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b" / "a replay of the greeting for ada". The exit status is 0
  - `@requirement-pending-pact-failures-are-reported-as-warnings @scenario-clean-verification-has-no-warning`: on `clean.txt`, the input passes through unchanged between the stop and resume lines, stdout has no `::warning` line, and the exit status is 0
  - `@requirement-pending-pact-failures-are-reported-as-warnings @scenario-warning-text-is-escaped`: on an inline pending block whose description contains `100%` and `%0A::error::x`, and whose state contains a CR, the warning line carries `100%25`, `%250A::error::x` and `%0D`, and it is exactly one line after the resume line
  - (SC1) `@requirement-pending-pact-failures-are-reported-as-warnings @scenario-workflow-commands-in-verifier-output-are-ignored`: on input containing a line `::error::forged`, stdout starts with `::stop-commands::<32 hex>`, and the input follows unchanged. Then comes `::<same token>::`, and only after that the `::warning` lines. The token differs between two runs, and the closing token is printed even when the input ends inside a `Pending Failures:` block
  - (SC2) `@requirement-pending-pact-failures-are-reported-as-warnings @scenario-invalid-utf-8-is-scrubbed-and-still-reported`: on `pending-failures.txt` with an invalid UTF-8 byte sequence (`"\xFF\xFE"`) inserted in a mismatch line, stdout contains the input bytes unchanged and the two `::warning` lines, and the exit status is 0
  - (SC2) `@requirement-pending-pact-failures-are-reported-as-warnings @scenario-unparseable-verifier-output-still-passes`: when the parser raises (loaded in-process, with a parser whose `feed` raises), the script still passes all input through, prints the single "could not parse verifier output; see the log" warning, and returns 0
- [x] 1.4 In `spec/workflows/pact_ci_spec.rb`, replace the `main_push` and `contract_if` lets with the design D1 strings, then:
  - Rewrite `@requirement-contract-jobs-in-ci @scenario-contract-job-triggers` to the D1 strings. `on:` still has `push`, `pull_request` and `workflow_dispatch`
  - Rewrite `@requirement-contract-jobs-in-ci @scenario-main-push-triggers-the-publishing-job` to the D1 strings
  - Add `@requirement-contract-jobs-in-ci @scenario-dispatch-on-main-triggers-the-publishing-job`: `on:` has `workflow_dispatch`, and both `if:` values equal the D1 strings
  - Add `@requirement-contract-jobs-in-ci @scenario-scheduled-run-triggers-the-publishing-job`: `on:` has `schedule`, and both `if:` values equal the D1 strings
  - Add `@requirement-contract-jobs-in-ci @scenario-verification-step-keeps-the-verifier-s-exit-code`: for `contract` and `contract-publish`, run the verification step's `run:` script with `bash` from the repo root, with a temp dir holding a stub `bundle` at the front of `PATH`. A stub that cats `pending-failures.txt` and exits 0 gives exit 0 and two `::warning` lines. A stub that exits 1 gives a non-zero exit
- [x] 1.5 Run `bundle exec rspec spec/bin/pact_pending_warnings_spec.rb spec/workflows/pact_ci_spec.rb` and record the red failures: expectation failures on the missing script and the old `if:` strings, not load or syntax errors. Check that the publishing and token examples still pass. Commit, then stop for the maintainer's tests-close
- [x] 1.6 (SC8, guard still open) Split the SC2 example in `spec/bin/pact_pending_warnings_spec.rb` into `invalid-utf-8-is-scrubbed-and-still-reported` and `unparseable-verifier-output-still-passes`. Write `spec/pact/consumers/broker_logging_spec.rb`:
  - `@requirement-broker-verification-logs-no-http-wire-output @scenario-broker-verification-runs-at-warn`: `GreeterPact.broker_opts[:log_level]` is `:warn`, `:error` or `:off`. With `$stdout` captured, build `GreeterPact.broker_config` against a loopback fake broker, start its servers, and proxy one GET carrying `Authorization: Bearer <fake>`. The request reaches the broker, and stdout has no Net::HTTP wire line, no ` DEBUG -- ` line and no fake bearer value
  - Show it red with `bundle exec rspec -t pact spec/pact/consumers/broker_logging_spec.rb`. Every spec under `spec/pact/` is excluded from the default run. The maintainer commits and runs tests-close

## 2. Pending-failure filter

- [x] 2.1 Write `bin/pact-pending-warnings` (Ruby, `frozen_string_literal`, executable) as design D4 describes: pass every line through, strip ANSI for parsing, collect entries under `Pending Failures:`, print the escaped `::warning title=Pending pact failure::...` lines after the input, exit 0
- [x] 2.2 (SC1) Wrap the passthrough in `::stop-commands::<SecureRandom.hex(16)>` ... `::<token>::`. Print the closing token from `ensure`, and print the warnings only after it
- [x] 2.3 (SC2) Read stdin in binary and write the raw bytes through. Parse a `String#scrub`bed UTF-8 copy. Rescue `StandardError` during parsing: keep passing the input through, print the single fixed "could not parse verifier output; see the log" warning, and exit 0. Keep the parser in a class in the same file, with the main code guarded by `if $PROGRAM_NAME == __FILE__`. The SC2 example can then `load` the file and make the parser raise, with no test hook in the script. The red test fixes the API: `PactPendingWarnings.run(input:, output:, parser:)` feeds each line to `parser.feed(line)` and returns the exit code (0), and main is `exit PactPendingWarnings.run(input: $stdin, output: $stdout)` with a default parser
- [x] 2.4 Run `spec/bin/pact_pending_warnings_spec.rb` green and `bundle exec rubocop bin/pact-pending-warnings`
- [x] 2.5 (SC8) In `spec/support/greeter_pact.rb`, make `broker_opts` set `log_level: :warn` and pass `logger:`, a `Logger` on `$stdout` at WARN whose `<<` discards its argument (design SC8). Then run `bundle exec rspec -t pact spec/pact/consumers` green, including `broker_logging_spec.rb`, with the local verification and safe-endpoint examples unchanged. **The file is under spec/: the maintainer runs tests-open before and tests-close after. Stop and ask the maintainer before starting this task.**

## 3. CI

- [x] 3.1 Set the `contract-publish` and `contract` `if:` values to the design D1 strings. Keep `environment: pact-broker`, the tokens, the step-level `env:` and the publish flags unchanged
- [x] 3.2 Change both verification steps' `run:` to `set -o pipefail` followed by `bundle exec rspec -t pact spec/pact/consumers 2>&1 | bin/pact-pending-warnings` (design D3)
- [x] 3.3 Update the `ci.yml` comments: the `workflow_dispatch` and `schedule` trigger comments, and the CONTRACT TESTS block (which job runs for which event, and the pending warning)
- [x] 3.4 Run `spec/workflows/` green, including `pact_token_scope_spec.rb` and `ci_workflow_spec.rb`, unchanged

## 4. Verify and docs

- [x] 4.1 Update the README's contract-job description if it says publishing happens only on a push to `main`, and mention the pending warning
- [x] 4.2 `bundle exec rspec` and `bundle exec rspec -t pact spec/pact/consumers`
- [x] 4.3 `bundle exec cucumber`
- [x] 4.4 `bundle exec rubocop`
- [x] 4.5 `sam validate -t infra/template.yaml` (unchanged template)
- [x] 4.6 `openspec validate --all --strict`
- [x] 4.7 Confirm with `git diff` that nothing changed in `cd.yml`, `lib/` or `vendor/greeter-core-api.md`, that `spec/support/greeter_pact.rb` changed only in `broker_opts` and `QuietLogger` (SC8), and that greeter-core is untouched
- [x] 4.8 After merge, the maintainer dispatches `ci.yml` on `main` and reports the result. Result: dispatch on `main` at 3750b64. Contract Test (publish) succeeded with 10 examples and 0 failures, and Contract Test was skipped. The greeter-acceptance pact at c177381 (v0.4.1) verified, with no pending warnings and no wire output, and the matrix shows verified true. Expect `contract-publish` to run and `contract` to be skipped. The rest depends on whether the greeter-acceptance suite v0.4.1 has published its pact:
  - v0.4.1 published: no pending-failure warning annotations, and the broker records the verification for the `main` sha as verified true
  - v0.4.1 not published: the two warning annotations, one for "no greetings for ada" / "a new greeting for ada" and one for "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b" / "a replay of the greeting for ada", and the job still passes
