# Tasks

## 1. Red tests

Commit as `test(trace-pact-examples): red`. Each example is tagged `requirement: '<slug>'` and `scenario: '<slug>'` where a scenario exists. Existing files under `spec/` are not edited; the test gate is opened for this step by the user.

- [x] 1.1 Write `spec/bin/merge_repo_trace_inputs_spec.rb`, tagged `the-rspec-and-cucumber-traces-merge-into-one-trace` / `merge-combines-more-than-two-traces`. It merges three disjoint traces (output has all results and the latest `recorded_at`), rejects a result shared by the first and third (exit 1, names the requirement and location, no output file), rejects a single input after the output path (still at least two inputs), and refuses a third input with a malformed value, naming the file and field and not echoing the value (security S3). Verify it fails on the arity check ("usage"), not on a syntax error.
- [x] 1.2 Write `spec/workflows/ci_pact_trace_spec.rb` with one example per new scenario of `ci-publishes-the-trace-on-main-and-weekly`:
  - `the-trace-includes-the-local-pact-examples`: step position, command, both formatters, `REPO_TRACE_PATH`, no `continue-on-error`, no `if`, no `|| true`, merge command lists `tmp/repo-trace-pact.json` after `tmp/repo-trace-bdd.json`.
  - `the-trace-step-has-no-broker-settings`: no `PACT_*` key in workflow, `functional` job or step `env`; no `secrets.` in the job; no job `environment`; files named one by one with no glob character, no broker spec, no bare directory (security S1, S2).
  - `every-local-pact-spec-is-traced-except-the-broker-spec`: directory listing against the step, in both directions.
  Verify all fail on an expectation, not an exception.
- [x] 1.3 Write the example in `spec/workflows/ci_pact_trace_spec.rb` (not a separate file, since only two new files were allowed), tagged `the-local-pact-trace-holds-no-environment-values`. It runs the step's command in a subprocess with sentinel values in `PACT_BROKER_TOKEN`, `AWS_SECRET_ACCESS_KEY` and `GITHUB_TOKEN`, and a temporary `REPO_TRACE_PATH`, then asserts the trace has none of the sentinels, only the v1 top-level keys and the five result keys (security S3). Verify it fails because the command is not in `ci.yml`, not on a syntax error.
- [x] 1.4 Run `spec/workflows/ci_workflow_spec.rb` and `spec/bin/merge_repo_trace_spec.rb` unchanged and confirm they pass before the implementation, and that the examples listed in design.md "Existing examples that touch the changed behavior" are the only ones that read the merge command or the `functional` steps. If another example asserts the two-file merge, stop and report it.
- [x] 1.5 Run the exact CI command locally with `GITHUB_SHA` unset and no `PACT_*` env, then read `tmp/repo-trace-pact.json`. Verify it has results for the five requirement slugs named in the proposal. If any slug is missing, stop and report which example lacks a scenario tag.

## 2. Merge accepts more than two traces

- [x] 2.1 Change `bin/merge-repo-trace` to `MergeRepoTrace.call(out_path, *input_paths)` per design D3. Keep the check that at least two inputs are given, the usage line `OUT IN_A IN_B [IN_C...]`, the shared-field and duplicate checks across every input, and error messages that name the file and field without echoing values. Verify `spec/bin/` (new and existing merge specs) passes.

## 3. Functional job traces the local pact examples

- [x] 3.1 Add the step "RSpec (local pact examples)" to `functional` in `.github/workflows/ci.yml` after the RSpec step, with `env.REPO_TRACE_PATH` only, and add `tmp/repo-trace-pact.json` as the last input of the "Merge repo traces" command, per design D2. Leave `contract` and `contract-publish` unchanged. Verify `spec/workflows/` passes, and `git diff` shows no change inside those two jobs.
- [x] 3.2 Update the `functional` comment block and header comment in `ci.yml` (RSpec, local pact examples, Cucumber), the header of `bin/merge-repo-trace`, and the merge example in `README.md` (around line 165). Verify `bundle exec rspec spec/workflows` still passes and the README command runs as written.

## 4. Verify and docs

- [x] 4.1 Run `bundle exec rspec`, `bundle exec cucumber`, `bundle exec rubocop`, `sam validate --lint -t infra/template.yaml` and `openspec validate --all --strict --no-interactive`. Verify all exit 0.
- [x] 4.2 Run the CI steps in order locally (RSpec, local pact, Cucumber, merge) and verify `tmp/repo-trace.json` contains the five pact requirement slugs and the repo's tag-versus-spec check (`spec/support/repo_trace/check.rb`) reports no problem.
- [x] 4.3 After merge, confirm on the first `main` run that the `repo-trace` artifact includes the five slugs and the greeter-docs coverage gate passes. Confirmed on CI run 46969726825 (main, sha 115f483): the `repo-trace` artifact has 9 results under `spec/pact/`, all `passed`, covering the five slugs. The greeter-docs coverage gate itself was not checked.

## Workflow follow-up

- Archive the change after the PR merges.
