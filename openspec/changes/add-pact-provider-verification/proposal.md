## Why

Consumers of the greeter HTTP API publish pacts to a Pact Broker, but nothing verifies them against greeter-http. A provider change that renames or retypes a response field (for example `count`) can ship and break a consumer with no signal. Provider verification in CI, plus `can-i-deploy` and deployment recording in CD, closes that gap. The broker's read/write token must not be exposed to pull request code, so the token is split by privilege.

## What Changes

- Add a pact-ruby v2 provider verification, `spec/pact/consumers/greeter_acceptance_spec.rb`, tagged `:pact`, run with `bundle exec rspec -t pact spec/pact/consumers`. It verifies all consumer pacts for provider `greeter-http`.
- The provider under test is the real Rack app built by `GreeterHttp::App.build` with an `InMemoryGreetingCounter` and the version-headers middleware. Nothing in verification touches DynamoDB or any AWS service.
- Provider states ("no greetings for ada", "ada has been greeted with key 0b0e3a52-6f1c-4b8e-9d2a-2f3c1e4d5a6b", "any state") set up the in-memory counter directly.
- Pacts come from the broker (`PACT_BROKER_BASE_URL`, a repository variable) using consumer version selectors `mainBranch`, `deployedOrReleased` and `matchingBranch`, with pending pacts enabled. Provider version is the git sha and provider branch is the branch name.
- Token scope: pull requests and non-main pushes verify with the read-only repository secret `PACT_BROKER_READ_TOKEN` and publish nothing. The read/write secret `PACT_BROKER_TOKEN` exists only in the `pact-broker` GitHub environment (main only). Only the main-push verification job, both can-i-deploy jobs and every record job declare `environment: pact-broker`.
- `ci.yml`: a `contract` job (all events except a push to `main`, read token, `PACT_PUBLISH_VERIFICATION_RESULTS=false`) and a `contract-publish` job (push to `main`, `pact-broker` environment, publishes results). Both run on push and pull request; `workflow_dispatch` is a new trigger.
- `cd.yml`: add `can-i-deploy-stage`, `can-i-deploy-prod`, `record-stage`, `record-prod` and `record-restore` jobs using `pactfoundation/pact-cli`. `restore-dev` gains an output `restored_sha`.
- `spec/pact/pact_helper.rb` (the rewind patch, typo already fixed by the user) is included in the red commit.
- Gemfile already contains `pact ~> 2.1` (test group); no new gem is expected.

## Capabilities

### New Capabilities
- `pact-provider-verification`: verification of consumer contracts against the real greeter-http Rack app, least-privilege broker credentials, and the broker gating (can-i-deploy, record-deployment) of CD.

### Modified Capabilities
None. The HTTP contract in `greeting-counter` is unchanged.

## Impact

- Repos touched: greeter-http only. greeter-core is not affected and must not be changed.
- Files: `spec/pact/consumers/greeter_acceptance_spec.rb` (new), `spec/pact/pact_helper.rb`, `.github/workflows/ci.yml`, `.github/workflows/cd.yml`, README for the new variables and secrets.
- GitHub configuration, already done by the repository owner: environment `pact-broker` (main only), secrets `PACT_BROKER_TOKEN` (in that environment) and `PACT_BROKER_READ_TOKEN` (repository), variable `PACT_BROKER_BASE_URL`. Broker environments `stage` and `prod` exist.
- CD gains jobs that can block a deploy when the broker says no or is unreachable. Fork pull requests fail the `contract` job for lack of secrets (accepted).

## Non-goals

- No change to the HTTP contract, `openapi.yaml`, or any application code under `lib/`.
- No change to greeter-core or to `vendor/greeter-core-api.md`.
- No consumer-side pact publishing or consumer tests.
- No Pact Broker webhooks or broker deployment/hosting.
- No `contract` job added to `release.needs` (can-i-deploy is the deploy-time guard).
- No AWS or DynamoDB access in verification.
- No `gh` commands run as part of this planning change.
