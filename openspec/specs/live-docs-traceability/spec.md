# live-docs-traceability Specification

## Purpose
Every requirement has a tagged test, and RSpec and Cucumber write a merged trace of slugs, statuses and locations that CI publishes for the live docs.

## Requirements

### Requirement: Every requirement has a tagged test
Every `### Requirement:` heading SHALL be covered by at least one RSpec example
tagged `requirement: '<slug>'` or one Cucumber scenario tagged
`@requirement-<slug>`, except a requirement that an active change (under
`openspec/changes/`, not `archive/`) lists under REMOVED Requirements. A slug is
the heading lowercased, each run of characters other than a-z and 0-9 replaced
by one `-`, and `-` trimmed from both ends. Scenario slugs come the same way.

#### Scenario: Slug rule turns headings into slugs
- **WHEN** the slug function is given the headings in the slug table (for example `Greet a guest and return a running count`, `Surfaces control/escape characters as an error`, `Gate ref and acceptance_ref must agree`, `Clock#now raises NotImplementedError`, `Equal names agree across ==, eql?, hash, and uniq`, `"  --Leading and trailing!!  "`) and every real requirement and scenario heading in this repo
- **THEN** it returns `greet-a-guest-and-return-a-running-count`, `surfaces-control-escape-characters-as-an-error`, `gate-ref-and-acceptance-ref-must-agree`, `clock-now-raises-notimplementederror`, `equal-names-agree-across-eql-hash-and-uniq`, `leading-and-trailing` for the examples, and a string of only lowercase letters, digits and single hyphens, unique within its capability, for every real heading

#### Scenario: Requirement with no tagged test fails and is named
- **WHEN** the trace check runs against a fixture `spec.md` containing a requirement that no RSpec example or Cucumber scenario is tagged with
- **THEN** rspec fails with a message naming that requirement's slug and the fixture file

#### Scenario: Greeting-counter scenarios are tagged one to one
- **WHEN** `features/greeting_counter.feature` is read
- **THEN** each of its 13 scenarios has exactly one `@requirement-<slug>` and one `@scenario-<slug>` tag matching a `greeting-counter` heading, all seven requirements are covered, and the feature has no feature-level `@requirement-` tag

#### Scenario: A requirement removed by an active change needs no tagged test
- **WHEN** the trace check runs against a fixture main `spec.md` with two untagged requirements, one listed under REMOVED Requirements by an active change and the other only by a change under `changes/archive/`
- **THEN** it reports no problem for the first, and still reports the second as having no tagged test

### Requirement: Tagged tests must match a requirement and scenario
A test whose requirement slug matches no known requirement, or whose scenario
slug is not a scenario of its requirement, SHALL fail the suite, naming the
slug and the test's file. Known headings come from main specs and from the
ADDED and MODIFIED sections of non-archived changes. Tags are read from
`spec/**/*.rb` and `features/**/*.feature`, excluding `spec/fixtures/**`.

#### Scenario: Unknown requirement slug fails and is named
- **WHEN** the trace check runs with an RSpec example, and separately a Cucumber scenario, tagged with the requirement slug `no-such-requirement`
- **THEN** rspec fails with a message naming `no-such-requirement` and the test's file and line

#### Scenario: Scenario slug is matched only within its requirement
- **WHEN** the trace check runs with a test whose scenario slug exists only under a different requirement, and another whose scenario slug equals its own requirement's slug
- **THEN** it fails naming the first test's scenario, requirement and file, and reports no problem for the second

#### Scenario: Requirements in in-flight changes are known
- **WHEN** a test is tagged with a requirement or scenario found only in an ADDED or MODIFIED section of a change that is not archived, or only in an archived change, or only in a REMOVED or RENAMED section
- **THEN** the first is known and reports no problem, and the others are reported as unknown with the test's file and line

#### Scenario: Fixture files are not scanned
- **WHEN** the trace check runs on the real repo, where `spec/fixtures/**` contains tags naming unknown requirements
- **THEN** it reports no problem caused by those fixture tags, and none for any real file

### Requirement: Repo trace contains only slugs, statuses, locations and run metadata
The RSpec formatter and the Cucumber writer SHALL each write a
`greeterhq.repo-trace.v1` file with one result per test tagged with both a
requirement and a scenario. Neither SHALL write descriptions, scenario names,
step text, failure messages or any field outside the schema, because those can
contain guest names.

#### Scenario: Formatter writes the v1 document
- **WHEN** a suite with one passing and one failing tagged example is run with the RSpec formatter
- **THEN** the file `tmp/repo-trace-spec.json` has `schema` `greeterhq.repo-trace.v1`, `repo` `greeter-http`, `sha` (`GITHUB_SHA` or `git rev-parse HEAD`), `recorded_at` (UTC ISO 8601), `run_id` (`GITHUB_RUN_ID` or `null`), and two `results` with statuses `passed` and `failed`, `source` `rspec`, and `spec/...rb:LINE` locations

#### Scenario: Cucumber writer writes the v1 document
- **WHEN** a fixture feature with one passing and one failing tagged scenario is run with the Cucumber writer
- **THEN** the file `tmp/repo-trace-bdd.json` has the same top-level fields and two `results` with statuses `passed` and `failed`, `source` `cucumber`, and `features/<file>:<line>` locations pointing at each `Scenario:` line

#### Scenario: Skipped and pending are told apart
- **WHEN** an RSpec example marked `skip` and one marked `pending` are run with the formatter, and a Cucumber scenario with a pending step and one whose steps are skipped (such as a `@smoke` scenario without `GREETER_BASE_URL`) are run with the writer
- **THEN** each result has status `skipped` or `pending` to match

#### Scenario: Writers refuse malformed values
- **WHEN** a tagged test has a requirement or scenario value that is not a lowercase slug, a location with a `.`, `..` or empty path segment, or the environment supplies a `GITHUB_SHA` that is not 40 hex characters or a `GITHUB_RUN_ID` that is not digits
- **THEN** the writer raises an error naming the field, without echoing the value, and writes no file

#### Scenario: Writers omit descriptions
- **WHEN** a tagged RSpec example whose description contains `Alice Smith`, and a tagged Cucumber scenario whose name and step text contain `Alice Smith`, are recorded
- **THEN** neither written file contains `Alice Smith`, and each result has exactly the keys `requirement`, `scenario`, `status`, `source`, `location`

### Requirement: The RSpec and Cucumber traces merge into one trace
`bin/merge-repo-trace` SHALL merge the RSpec and Cucumber trace files, and any
further trace files given to it (at least two inputs in all), into one
`greeterhq.repo-trace.v1` file that contains every result from all of them. It
SHALL fail and write nothing when the inputs differ in `schema`, `repo`, `sha`
or `run_id`, or when the same result appears in more than one input.

#### Scenario: Merge combines both traces
- **WHEN** an RSpec trace and a Cucumber trace with the same schema, repo, sha and run_id and disjoint results are merged
- **THEN** the output has the same schema, repo, sha and `run_id`, the later of the two `recorded_at` values, and all results from both files

#### Scenario: Merge combines more than two traces
- **WHEN** three traces with the same schema, repo, sha and run_id and disjoint results are merged, and separately the first and third trace share a result
- **THEN** the first merge writes the same schema, repo, sha and `run_id`, the latest of the three `recorded_at` values, and all results from all three files, and the second exits non-zero naming that requirement and location and writes no output file

#### Scenario: Merge rejects mismatched inputs
- **WHEN** the two files differ in `schema`, `repo`, `sha` or `run_id` (including one `null` and one non-null `run_id`)
- **THEN** the merge exits non-zero with a message naming the differing field and writes no output file

#### Scenario: Merge rejects inputs outside the v1 shape
- **WHEN** an input has an unknown top-level key, a `schema` other than `greeterhq.repo-trace.v1`, a `repo` other than `greeter-http`, a `sha`, `run_id` or `recorded_at` that does not match its pattern (even when both inputs agree), a result with an extra key, a `status` outside `passed|failed|pending|skipped`, a `source` other than `rspec` or `cucumber`, or a requirement, scenario or location that does not match its pattern for that source
- **THEN** the merge exits non-zero naming the file and field and writes no output file

#### Scenario: Merge rejects a duplicated result
- **WHEN** the same requirement, scenario and location appear in both files
- **THEN** the merge exits non-zero with a message naming that requirement and location and writes no output file

### Requirement: CI publishes the trace on main and weekly
CI SHALL run RSpec with the formatter, then the local pact examples with the
formatter, and then Cucumber in the `functional` job on every push and pull
request, and merge the three traces. The local pact step SHALL fail the job on
any failure. Only on push to `main` and on the weekly schedule SHALL CI upload
the merged trace as artifact `repo-trace` and send `repository_dispatch`
`docs-refresh` to `greeterhq/greeter-docs`. A failed `functional` job SHALL
publish no trace and send no dispatch.

#### Scenario: Functional job writes and merges both traces
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** `functional` runs rspec with `--format RepoTraceFormatter` and `REPO_TRACE_PATH=tmp/repo-trace-spec.json`, runs cucumber with `REPO_TRACE_PATH=tmp/repo-trace-bdd.json`, and then runs `bin/merge-repo-trace tmp/repo-trace.json` on both files and on `tmp/repo-trace-pact.json`, on every event that runs `functional`

#### Scenario: The trace includes the local pact examples
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** `functional` has a step after the RSpec step and before "Merge repo traces" that runs `bundle exec rspec -t pact` on the local pact files with `--format progress --format RepoTraceFormatter` and `REPO_TRACE_PATH=tmp/repo-trace-pact.json`, the step sets neither `continue-on-error` nor `if` and its `run:` has no `|| true`, and the "Merge repo traces" command lists `tmp/repo-trace-pact.json`

#### Scenario: The trace step has no broker settings
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** no `env` key starting with `PACT_` exists at workflow level, at `functional` job level or on the local pact step, the step and the `functional` job reference no `secrets.` and the job has no `environment`, and the step names its spec files one by one, with no glob character, no `spec/pact/consumers/greeter_acceptance_spec.rb` and no bare directory `spec/pact/consumers`

#### Scenario: The local pact trace holds no environment values
- **WHEN** the local pact step's command is run with sentinel values in `PACT_BROKER_TOKEN`, `AWS_SECRET_ACCESS_KEY` and `GITHUB_TOKEN`
- **THEN** `tmp/repo-trace-pact.json` contains none of the sentinel values, has only the top-level keys of the v1 schema, and each result has exactly the keys `requirement`, `scenario`, `status`, `source`, `location`

#### Scenario: Every local pact spec is traced except the broker spec
- **WHEN** the files in `spec/pact/consumers/` are listed and `.github/workflows/ci.yml` is parsed
- **THEN** every file in that directory except `greeter_acceptance_spec.rb` is named in the local pact step, and the step names no file that is not in the directory

#### Scenario: Trace is uploaded only on main and weekly
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the schedule is `17 6 * * 1`, and the `functional` step that uploads `repo-trace` runs only after the tests passed and only when `github.event_name == 'schedule' || (github.event_name == 'push' && github.ref == 'refs/heads/main')`, with `retention-days: 90` and `if-no-files-found: error`

#### Scenario: Notify-docs dispatches docs-refresh
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** `notify-docs` has `needs: functional`, `permissions: {}`, the same gate, a token from `actions/create-github-app-token@v3` (client-id `vars.DISPATCH_APP_CLIENT_ID`, private-key `secrets.DISPATCH_APP_PRIVATE_KEY`, owner `greeterhq`, repositories `greeter-docs`), and a `docs-refresh` dispatch with `client_payload[repo]=greeter-http`

#### Scenario: Workflow credentials are least-privilege
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the top-level `permissions` is exactly `{contents: read}`, only `release` and `bump-core` grant `write`, `notify-docs` has `permissions: {}`, the mint step requests only `permission-contents: write`, does not set `skip-token-revoke` and is directly before the dispatch step, the app token reaches `gh` only as `GH_TOKEN` in `env`, and no `run:` step of `notify-docs` or of the trace steps contains a `${{` expression

#### Scenario: Runs on main and weekly runs always finish
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** `concurrency.group` is `ci-${{ github.event_name }}-${{ github.ref }}` and `concurrency.cancel-in-progress` is `${{ github.event_name == 'pull_request' }}`, so only a superseded pull request run is cancelled and a run on `main`, a weekly run and a dispatch run always finish and publish

#### Scenario: Scheduled run creates no release or deployment
- **WHEN** `.github/workflows/ci.yml` and `.github/workflows/cd.yml` are parsed
- **THEN** the publish gate excludes pull requests, tag pushes and `repository_dispatch`, `release` runs only for a `v*` tag ref, `bump-core` runs only for `repository_dispatch`, and `cd.yml` runs only on the `deploy-release` dispatch

#### Scenario: The old traceability report is gone
- **WHEN** `features/support/` and `.github/workflows/ci.yml` are inspected
- **THEN** `features/support/traceability.rb` does not exist, and no job uploads `traceability-report` or `tmp/traceability.json`

### Requirement: A scheduled prod smoke publishes a trace
`.github/workflows/smoke-prod.yml` SHALL be the only workflow that publishes
prod smoke evidence. It SHALL run the `@smoke` Cucumber scenarios against the
committed prod base URL, fail unless the trace records
`deployed-stage-exposes-version-headers` as `passed`, and only then upload the
trace as artifact `repo-trace-smoke-prod`. It SHALL hold no credentials beyond
a read-only `GITHUB_TOKEN`.

#### Scenario: Smoke runs daily, on demand and after CD
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** its triggers are exactly `schedule` with the single cron `17 6 * * *`, `workflow_dispatch`, and `workflow_run` with `workflows: [CD]` and `types: [completed]`

#### Scenario: Job runs only on main and skips a failed CD run
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** the workflow has exactly one job, and its `if` is `github.ref == 'refs/heads/main' && (github.event_name != 'workflow_run' || github.event.workflow_run.conclusion == 'success')`

#### Scenario: Workflow holds no credentials
- **WHEN** `.github/workflows/smoke-prod.yml` is read
- **THEN** the top-level `permissions` is exactly `{contents: read}`, no job declares `permissions`, the file contains no `secrets.` or `vars.` reference, no step uses an `aws-actions/` action or runs `aws` or `sam`, and the only `github.event.` reference in the file is `github.event.workflow_run.conclusion`, inside the job `if`

#### Scenario: Base URL is the committed prod endpoint
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** the top-level `env.GREETER_BASE_URL` is exactly `https://dhsuw1brrc.execute-api.eu-west-2.amazonaws.com`, and no job or step overrides it

#### Scenario: Smoke checks out the triggering commit
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** the first step uses `actions/checkout@v5` with no `ref` input and with `persist-credentials: false`, and the next step uses `ruby/setup-ruby@v1` with `bundler-cache: true`

#### Scenario: Cucumber runs only smoke scenarios and writes the trace
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** exactly one step runs `bundle exec cucumber --tags @smoke --format progress`, and that step's `env.REPO_TRACE_PATH` is `tmp/repo-trace-smoke-prod.json`

#### Scenario: A skipped version-headers smoke fails the run
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** a step after the cucumber step and before the upload step runs `jq -e` on `tmp/repo-trace-smoke-prod.json`, and its filter names `.results`, `.requirement == "deployed-stage-exposes-version-headers"` and `.status == "passed"`

#### Scenario: Trace is uploaded only after a passing run
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** the last step uses `actions/upload-artifact` with `name: repo-trace-smoke-prod`, `path: tmp/repo-trace-smoke-prod.json`, `retention-days: 90` and `if-no-files-found: error`, and has no `if`

#### Scenario: Actions are pinned as in CI
- **WHEN** `.github/workflows/smoke-prod.yml` and `.github/workflows/ci.yml` are parsed
- **THEN** every `uses:` in `smoke-prod.yml` names an action that `ci.yml` also uses, at the same ref as in `ci.yml`

#### Scenario: Run blocks contain no expressions
- **WHEN** `.github/workflows/smoke-prod.yml` is parsed
- **THEN** no step's `run:` value contains `${{`

### Requirement: The functional job has a timeout
The `functional` job of `ci.yml`, named "Functional Test", SHALL set `timeout-minutes: 15`, so a hung step ends the job instead of holding the runner for the default six hours.

#### Scenario: Functional Test job times out after 15 minutes
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the job named "Functional Test" has `timeout-minutes` equal to `15`
- Maps to: `spec/workflows/ci_functional_job_spec.rb`

### Requirement: Functional job checkouts do not persist credentials
Every `actions/checkout` step in the `functional` job SHALL set `persist-credentials: false`, so the job token is not left in the checkout's git config for later steps.

#### Scenario: Every functional checkout drops the token
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the `functional` job has at least one `actions/checkout` step, and each one has `with.persist-credentials` equal to `false`
- Maps to: `spec/workflows/ci_functional_job_spec.rb`
