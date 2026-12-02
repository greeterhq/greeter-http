## MODIFIED Requirements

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
