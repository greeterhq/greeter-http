## 1. Red tests

Each example is tagged `@requirement-<slug>` and `@scenario-<slug>`, written as RSpec metadata `requirement: '<slug>', scenario: '<slug>'` (the convention of the existing workflow specs). The local-fixture and endpoint specs live in `spec/pact/consumers/` so the `contract` job runs them; their shared support (`GreeterPact.local_config`, `.broker_config`, `.check_broker_url!`) is `spec/support/greeter_pact.rb`, written in group 2. Commit as `test(add-pact-provider-verification): red`, including `spec/pact/pact_helper.rb`. Show each red for the right reason. Do not edit spec/ or features/ afterwards to make them pass.

- [ ] 1.1 Include the user-fixed `spec/pact/pact_helper.rb` (rewind patch) in the red commit
- [ ] 1.2 Moved to 2.2. (Was: write `spec/pact/consumers/greeter_acceptance_spec.rb` (`:pact`), the broker verification, with the `http_pact_provider` setup and the three provider states; confirm red (no pact source / undefined helper), not a syntax error. This is the production run and carries no scenario tag; the scenarios are tested against local fixtures in 1.3 to 1.4. It cannot be red without a load error, so it is written as wiring in 2.2.)
- [x] 1.3 Write local pact fixtures under `spec/fixtures/pact/` and `spec/pact/consumers/local_verification_spec.rb`, verifying them with the same provider states, one example per scenario:
  - `@requirement-verify-consumer-pacts-against-the-real-rack-app @scenario-response-matches-the-consumer-contract`: state "no greetings for ada", `201` with integer `count`, verification passes
  - `@requirement-verify-consumer-pacts-against-the-real-rack-app @scenario-replay-state-returns-the-stored-greeting`: state "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b", replay returns `200`, verification passes
  - `@requirement-verify-consumer-pacts-against-the-real-rack-app @scenario-provider-state-is-not-defined`: unknown state, verification fails
  - `@requirement-detect-breaking-changes-to-the-response-body @scenario-count-renamed`: app wrapped to rename `count`, verification fails
  - `@requirement-detect-breaking-changes-to-the-response-body @scenario-count-retyped`: app wrapped to return `count` as a string, verification fails
- [x] 1.4 Add to `spec/pact/consumers/local_verification_spec.rb`:
  - `@requirement-verification-touches-no-aws-service @scenario-no-aws-credentials-or-endpoint`: AWS env cleared, `Aws::DynamoDB::Client.new` stubbed to raise, verification completes and the stub is never called
- [x] 1.5 Write `spec/workflows/pact_ci_spec.rb`, one example per scenario:
  - `@requirement-pact-sources-and-result-publishing @scenario-pull-request-run-does-not-publish`: `contract` sets `PACT_PUBLISH_VERIFICATION_RESULTS: "false"`
  - `@requirement-pact-sources-and-result-publishing @scenario-main-run-publishes`: `contract-publish` sets `PACT_PUBLISH_VERIFICATION_RESULTS: "true"`, `PACT_PROVIDER_VERSION` from the commit sha and `PACT_PROVIDER_BRANCH` from the ref name
  - `@requirement-contract-jobs-in-ci @scenario-contract-job-triggers`: `on:` has `push`, `pull_request` and `workflow_dispatch`; `contract` runs `bundle exec rspec -t pact spec/pact/consumers` and its `if` excludes a push to `main`; `contract-publish`'s `if` is false for those events
  - `@requirement-contract-jobs-in-ci @scenario-main-push-triggers-the-publishing-job`: `contract-publish`'s `if` is true only for a push to `main`, it runs the same command, and `contract`'s `if` is false for that event
  - `@requirement-unprivileged-verification-uses-a-read-only-token @scenario-pull-request-job-has-no-read-write-token`: `contract` declares no `environment`, references `secrets.PACT_BROKER_READ_TOKEN` and not `secrets.PACT_BROKER_TOKEN`
- [x] 1.6 Write `spec/workflows/pact_cd_spec.rb`, one example per scenario:
  - `@requirement-broker-gates-deployment @scenario-stage-can-i-deploy-says-no`: `can-i-deploy-stage` runs `can-i-deploy --pacticipant greeter-http --version` (resolve sha) `--to-environment stage --retry-while-unknown 6 --retry-interval 10`; `deploy-dev` needs it and has no `if` that overrides a failed need
  - `@requirement-broker-gates-deployment @scenario-prod-can-i-deploy-says-no`: `can-i-deploy-prod` needs `gate` and runs `--to-environment prod`; `deploy-prod` (the only `environment: prod` job) needs it and has no `if` that overrides a failed need
  - `@requirement-broker-records-stage-and-prod-deployments @scenario-gate-passes`: `record-stage` needs `gate` and runs `record-deployment --pacticipant greeter-http --version` (resolve sha) `--environment stage`
  - `@requirement-broker-records-stage-and-prod-deployments @scenario-prod-smoke-passes`: `record-prod` needs `deploy-prod` and runs `record-deployment ... --environment prod`
  - `@requirement-broker-records-stage-and-prod-deployments @scenario-prod-smoke-fails`: `record-prod` has no `if` with `always()` or `failure()`, so a failed `deploy-prod` (smoke failure and rollback) skips it
  - `@requirement-broker-records-the-restored-dev-version @scenario-dev-restored-after-a-failed-gate`: `restore-dev` outputs `restored_sha` from the `restored` step, which comes after "Smoke dev (bin/smoke)" and before "Fail the run"; `record-restore` needs `restore-dev`, has `if: always() && needs.restore-dev.outputs.restored_sha != ''` and records it with `--environment stage`
  - `@requirement-broker-records-the-restored-dev-version @scenario-restore-did-not-happen`: `record-restore`'s `if` is false when `restored_sha` is empty (evaluated for a skipped `restore-dev` and for one that failed before the `restored` step)
- [x] 1.7 Write `spec/workflows/pact_token_scope_spec.rb`, one example per scenario:
  - `@requirement-read-write-token-is-confined-to-the-pact-broker-environment @scenario-privileged-jobs-use-the-pact-broker-environment`: only `contract-publish`, both can-i-deploy jobs and the three record jobs declare `environment: pact-broker`, and `secrets.PACT_BROKER_TOKEN` is referenced only in those jobs
  - `@requirement-broker-token-is-passed-by-name @scenario-token-is-passed-by-name`: every pact-cli `docker run` passes `-e PACT_BROKER_TOKEN` and `-e PACT_BROKER_BASE_URL` without a value, and no `run:` contains `${{ secrets.`
  - `@requirement-pact-jobs-run-only-trusted-code-and-inputs @scenario-no-pull-request-target-trigger` (S4): `pull_request_target` is absent from `ci.yml`
  - `@requirement-pact-jobs-run-only-trusted-code-and-inputs @scenario-no-expressions-in-pact-run-scripts` (S5): no pact-related `run:` contains `${{`
  - `@requirement-pact-jobs-fail-closed-and-limit-token-exposure @scenario-token-exposure-is-limited-to-the-step-that-uses-it` (S8): token only in step `env:`, no checkout in can-i-deploy and record jobs, `persist-credentials: false` on pact checkouts, no `set -x`
- [x] 1.8 Add to `spec/workflows/pact_cd_spec.rb`, one example per scenario:
  - `@requirement-pact-jobs-run-only-trusted-code-and-inputs @scenario-restore-tag-and-sha-are-validated` (S6): run the `restored` step script with a bad tag (no `gh api` call, non-zero exit, no `restored_sha`) and with a stubbed `gh` returning a bad sha (non-zero exit, no `restored_sha`)
  - `@requirement-pact-jobs-fail-closed-and-limit-token-exposure @scenario-pact-cli-image-pinned-by-digest` (S7): every `pactfoundation/pact-cli` reference matches `@sha256:[0-9a-f]{64}`
  - `@requirement-pact-jobs-fail-closed-and-limit-token-exposure @scenario-no-pact-step-ignores-failure` (S9): no pact step sets `continue-on-error` and no pact `run:` contains `|| true`
- [x] 1.9 Write `spec/pact/consumers/safe_endpoints_spec.rb`, one example per scenario:
  - `@requirement-pact-verification-uses-only-safe-endpoints @scenario-verifier-servers-bind-to-loopback` (S10): the provider-setup and proxy servers listen only on `127.0.0.1` or `::1`; if design.md S10 records that pact-ruby cannot bind them, the example is pending with that reason
  - `@requirement-pact-verification-uses-only-safe-endpoints @scenario-broker-url-must-use-https` (S11): the URL check rejects a non-loopback `http://` URL before any broker call and accepts `https://` and loopback `http://`; the CD pact jobs run the same check before pact-cli

## 2. Provider verification

- [ ] 2.1 Create `spec/support/greeter_pact.rb` (`GreeterPact.local_config`, `.broker_config`, `.check_broker_url!`) with provider state setup on one `InMemoryGreetingCounter` ("no greetings for ada", "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b", "any state"). An unknown provider state must raise so verification fails. **The file is under spec/: the maintainer runs tests-open before and tests-close after. Stop and ask the maintainer before starting this task.**
- [ ] 2.2 Write `spec/pact/consumers/greeter_acceptance_spec.rb` (moved from 1.2) as wiring: `http_pact_provider 'greeter-http'` using `GreeterPact`, with `GreeterHttp::App.build(greeting_counter:)` as `app:`; set selectors, pending, provider version/branch, publish flag from env with local git fallbacks. **The file is under spec/: the maintainer runs tests-open before and tests-close after. Stop and ask the maintainer before starting this task.**
- [ ] 2.3 Run `bundle exec rspec -t pact spec/pact/consumers` against a local pact dir; confirm count rename/retype fails
- [ ] 2.4 Bind the verifier's provider-setup and proxy servers to loopback if the gem supports it; otherwise record the exception in design.md (S10)
- [ ] 2.5 Refuse a non-HTTPS `PACT_BROKER_BASE_URL` unless it is a loopback address (S11)

## 3. CI

- [ ] 3.1 Add `workflow_dispatch:` to `ci.yml` triggers
- [ ] 3.2 Add the `contract` job (read token set only on the verification step, no environment, publish `false`, checkout with `persist-credentials: false`)
- [ ] 3.3 Add the `contract-publish` job (push to `main`, `environment: pact-broker`, token set only on the verification step, publish `true`, checkout with `persist-credentials: false`)

## 4. CD

- [ ] 4.1 Add `can-i-deploy-stage`; make `deploy-dev` need it
- [ ] 4.2 Add `record-stage` after the gate passes
- [ ] 4.3 Add `can-i-deploy-prod` (needs `gate`); make `deploy-prod` need it
- [ ] 4.4 Add `record-prod` after `deploy-prod`
- [ ] 4.5 In `restore-dev`, add the `restored` step (validate `GOOD_TAG` against `^v[0-9]+\.[0-9]+\.[0-9]+$`, sha via `gh api`, validate 40 hex) after the smoke and before the final failing step, and the `restored_sha` job output
- [ ] 4.6 Add `record-restore` (`needs: [restore-dev]`, `if: always() && needs.restore-dev.outputs.restored_sha != ''`)
- [ ] 4.7 Pin `pactfoundation/pact-cli` by `@sha256:` digest; set the token only in the docker step's `env:`; pass broker values with `-e NAME` only; check the base URL is HTTPS; no checkout in can-i-deploy and record jobs; no `continue-on-error` or `|| true`
- [ ] 4.8 Update the header comment of `cd.yml` with the new flow and required secrets and variables

## 5. Verify and docs

- [ ] 5.1 Document `PACT_BROKER_BASE_URL`, `PACT_BROKER_READ_TOKEN`, the `pact-broker` environment and the local run command in the README (setup is already done in GitHub). State that the `pact-broker` environment must have a `main`-only deployment branch policy and no required reviewers (S1, S2), and that the read token must be read-scoped (S3)
- [ ] 5.2 `bundle exec rspec` and `bundle exec rspec -t pact spec/pact/consumers`
- [ ] 5.3 `bundle exec cucumber`
- [ ] 5.4 `bundle exec rubocop`
- [ ] 5.5 `sam validate -t infra/template.yaml` (unchanged template)
- [ ] 5.6 `openspec validate --all --strict`
- [ ] 5.7 Confirm `git diff` shows no change under greeter-core, `lib/` or `vendor/greeter-core-api.md`
