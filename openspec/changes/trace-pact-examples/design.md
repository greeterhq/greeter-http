# Design

## Context

See proposal.md for motivation. Today `functional` runs RSpec (`REPO_TRACE_PATH=tmp/repo-trace-spec.json`), Cucumber (`tmp/repo-trace-bdd.json`), then `bin/merge-repo-trace tmp/repo-trace.json <spec> <bdd>`. `bin/merge-repo-trace` accepts exactly `OUT IN_A IN_B` (`MergeRepoTrace.call(out, first, second)`). `contract` and `contract-publish` already run `bundle exec rspec -t pact spec/pact/consumers`, but they produce no trace. Of the four files in `spec/pact/consumers/`, `local_verification_spec.rb` clears `PACT_*` around each example, and `greeter_acceptance_spec.rb` is the broker spec.

## Goals / Non-Goals

**Goals:**
- The merged trace contains results for the five local pact requirements.
- The new step cannot reach the broker, even by accident.

**Non-Goals:**
- Tracing `greeter_acceptance_spec.rb`. Broker results need broker secrets, which `functional` must not hold.
- Changing the trace schema, formatter or pact tagging.

## Decisions

**D1. A separate step with an explicit file list.** The step names the three local files instead of the directory. Naming the directory would pull in the broker spec. A new local pact file must be added to the list, and the spec check (scenario "Every local pact spec is traced except the broker spec") fails until it is. The check compares `Dir['spec/pact/consumers/*_spec.rb']` minus `greeter_acceptance_spec.rb` with the files named in the step, in both directions. Alternative: a glob with the broker spec excluded in the shell. Rejected, because it would silently include a new broker-like file.

**D2. Step shape.** Name `RSpec (local pact examples)`. It sets only `env.REPO_TRACE_PATH: tmp/repo-trace-pact.json`, no `if`, no `continue-on-error`, no `|| true`, and a single-line `run:` with no `${{`. The step's exit code is rspec's, so any failure fails the job and stops the later steps (including the upload). It sits directly after the "RSpec (unit + security; :integration excluded)" step. The `functional` job has no `environment`, and the step sets no `PACT_*` and references no secrets, so the pact helper sees no broker settings and the broker spec could not run anyway.

**D3. Variadic merge.** `MergeRepoTrace.call(out_path, *input_paths)` requires at least two inputs. It loads and validates each input with the existing `load`, compares the shared fields of every input with the first, rejects a duplicate key across any pair (an accumulating `seen` set, keeping the existing error message), and writes the maximum `recorded_at` and the sorted union of results. The command line becomes `OUT IN_A IN_B [IN_C...]`; fewer than three arguments still prints the usage and exits non-zero. Alternative: merge twice in CI. Rejected, because it needs an intermediate file and a second step to keep in order.

**D4. Spec header unchanged.** The requirement "The RSpec and Cucumber traces merge into one trace" keeps its name, because renaming changes its slug and every tag that uses it. Its text now covers further inputs.

**D5. Test placement.** New workflow examples go in `spec/workflows/ci_pact_trace_spec.rb`. New merge examples go in `spec/bin/merge_repo_trace_inputs_spec.rb`. Both are new files so no existing example is edited.

## Risks / Trade-offs

- [An existing example asserts the two-file merge command] → Reviewed: `ci_workflow_spec.rb:113-119` uses a substring check that holds when `tmp/repo-trace-pact.json` is the last merge input (see "Existing examples" below). Task 1.4 re-checks before implementation. If an existing example fails because of this change, stop and ask. Do not edit it to make it pass.
- [Pact examples lack a `scenario` tag, so the formatter skips them and the trace still has no result] → Task 1.4 runs the exact CI command locally and reads the trace for the five requirement slugs before the workflow is changed.
- [A pact example fails in the `functional` job although it passes in `contract`] → That is a real failure and fails the job by design. The first CI run is the check.
- [`unit_rspec_step` in `ci_workflow_spec.rb` picks the first `bundle exec rspec` step] → The new step comes after the RSpec step, so the lookup is unchanged.

## Security considerations

Review of the step against the three required points. The step runs on `pull_request` (including forks) and `push`, with the workflow's `contents: read` token and no other credential.

| # | Finding | Decision |
|---|---------|----------|
| S1 | **No secrets and no `PACT_*` env.** `ci.yml` has no workflow-level or `functional` job-level `env` with `PACT_*` or secrets today, and the step adds none. A future workflow or job `env: PACT_*` would reach the step, though, and the planned test only checked the step's own `env`. | Needs code. Test the effective env (workflow, job, step) and `secrets.` references (task 1.2). Spec scenario "The trace step has no broker settings" now says so. |
| S2 | **Cannot reach the broker.** `greeter_acceptance_spec.rb`, the only example that contacts a broker, is not named, and the step does not name the directory. The three local files also delete `PACT_*` around each example, and `broker_logging_spec.rb` talks only to a loopback fake broker. No token is present, so even a reached broker could not be authenticated. A glob such as `spec/pact/consumers/*_spec.rb` would pull the broker spec in. | Needs code. The test rejects any glob character and the bare directory in the step (task 1.2). The completeness check (D1) already stops the broker spec from being added by name. |
| S3 | **The trace holds no tokens or env values.** `RepoTraceFormatter` reads only the requirement and scenario tags, the status and the location, validates each, and never reads descriptions or failure messages. `sha`, `run_id` and `recorded_at` come from `GITHUB_SHA`, `GITHUB_RUN_ID` and the clock, each pattern-checked. The merge validates every input, so an unknown key or value is refused. | Needs code to prove it for the pact files: run the real command with sentinel values and read the trace (task 1.3). A malformed third input to the merge must be refused naming the file and field, not echoing the value (task 1.1). |
| S4 | **Console log.** `--format progress` prints failure messages to the public Actions log. The step holds no real secret, so a message cannot contain one. `GITHUB_TOKEN` is masked by Actions. | Accepted, no change. |
| S5 | **Persisted checkout credential.** `functional` uses `actions/checkout@v5` without `persist-credentials: false`, so the read-only `GITHUB_TOKEN` stays in `.git/config` while the pull request's test code runs. The existing RSpec and Cucumber steps already run with it, and the new step adds no new exposure. | Accepted, out of scope. Changing the checkout would touch the whole job. Recorded for a separate change. |
| S6 | **Expressions and new actions.** The step has no `${{` in `run:` and adds no `uses:`. The existing "interpolates no expression" example selects any `functional` step that sets `REPO_TRACE_PATH`, so it covers the new step. | No change. |

## Existing examples that touch the changed behavior

None needs editing, provided `tmp/repo-trace-pact.json` is appended after `tmp/repo-trace-bdd.json` in the merge command.

- `spec/workflows/ci_workflow_spec.rb:113-119` asserts the squished merge `run` includes `bin/merge-repo-trace tmp/repo-trace.json tmp/repo-trace-spec.json tmp/repo-trace-bdd.json`. This is a substring check, so it holds only with the pact path last.
- `spec/workflows/ci_workflow_spec.rb:66-71` (`unit_rspec_step`, used at 102, 118, 124) takes the first `functional` step containing `bundle exec rspec` and not `spec/integration`. It stays the RSpec step because the new step comes later.
- `spec/workflows/ci_workflow_spec.rb:190-194` and the example after it select `functional` steps that set `REPO_TRACE_PATH` or run something with `repo-trace`, and assert no `${{` in their `run:`. The new step is selected and must pass.
- `spec/bin/merge_repo_trace_spec.rb:36-40` runs the script with exactly three arguments, which stays valid. Lines 10-11 only describe `OUT IN_A IN_B` in a comment.

## Migration Plan

One PR. Rollback is a revert. After it merges, the next `main` push uploads a `repo-trace` that includes the pact results, and `notify-docs` triggers greeter-docs.
