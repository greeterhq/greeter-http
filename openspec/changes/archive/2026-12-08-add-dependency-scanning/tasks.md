# Tasks

Tests carry `requirement:` and `scenario:` metadata with the slugs in design.md, as in the existing workflow specs. Never edit a test to make it pass; if one looks wrong, stop and say so.

- Group 1 is the only group that edits `spec/`. The owner opens the guard (`touch tmp/allow-test-edits`) before it and closes it (`rm tmp/allow-test-edits`) after it. The agent does neither, and answers no prompt on the owner's behalf.
- The agent never commits. The owner commits `test(add-dependency-scanning): red`, then `feat(add-dependency-scanning): ...`.
- The agent writes no SHA, edits no pinact comment and does not run pinact; the owner does in 2.5.
- greeter-core and `lib/` are not touched. `bin/security-scan` is not changed. `cd.yml` changes only by its action pins (the owner's pinact run). If a task seems to need more, stop.

## 1. Red tests

- [x] 1.1 Edit the existing examples that find or compare an action by tag so they match the action name (design.md table): `spec/workflows/ci_workflow_spec.rb` lines 162, 186, 287, 295, 316; `spec/workflows/cd_workflow_spec.rb` line 349; `spec/workflows/smoke_prod_workflow_spec.rb` lines 128 and 131. Keep `GATE_USES` (`cd_workflow_spec.rb` line 23) on its suite tag. Read how `find_step` matches first. Verify `bundle exec rspec spec/workflows` stays green and `grep -rn "@v[0-9]" spec --include=*.rb` lists only `GATE_USES` and fixture text.
- [x] 1.2 Copy `spec/fixtures/action_pins/{tag_only,short_sha,sha_without_comment,acceptance_refs}.yml` from greeter-cli unchanged, and add `spec/fixtures/action_pins/major_only.yml` (`aws-actions/setup-sam@<40 hex> # v2` and `actions/checkout@<40 hex> # v5`, made-up SHAs). Write `spec/bin/check_action_pins_spec.rb` from greeter-cli's `spec/unit/bin/check_action_pins_spec.rb`, adapting the paths (`repo_root` is two levels up here) and adding one example for "Major-only action accepts a major tag comment": exit non-zero, the `actions/checkout` line reported with "SHA has no exact vX.Y.Z tag comment", the `setup-sam` line not reported. Verify red because `bin/check-action-pins` does not exist (expectation failure, not a syntax error).
- [x] 1.3 Write `spec/workflows/dependabot_config_spec.rb` from greeter-cli's (3 examples, honouring `DEPENDABOT_CONFIG`). Verify red because `.github/dependabot.yml` does not exist.
- [x] 1.4 Write `spec/workflows/security_ci_spec.rb` from greeter-cli's, adapted: the Security Test example reads `./bin/security-scan` and `STRICT` and checks `.bundler-audit.yml` is untracked; add the release-dispatch example (only the `release` job sends `deploy-release`, it is that job's last step, it needs `Security Test`, `cd.yml` triggers only on that dispatch); keep the pin-every-action and pinact-lint examples. Honour `CI_WORKFLOW`, `CD_WORKFLOW` and `SECURITY_SCAN`. Verify red for the pin and pinact examples.
- [x] 1.5 Copy `spec/fixtures/advisory/{Gemfile.lock,db/gems/rack/CVE-2019-16782.yml}` from greeter-cli unchanged. Write `spec/security/advisory_scan_spec.rb` from greeter-cli's (honours `ADVISORY_FIXTURE`; no network, no `--update`).
- [x] 1.6 Mutated-copy proofs for the three green-on-arrival examples (advisory, Security Test no-bypass, release dispatch), as listed in design.md. Put the copies under `tmp/` (git-ignored), run each example once through `CI_WORKFLOW`, `CD_WORKFLOW`, `SECURITY_SCAN` or `ADVISORY_FIXTURE`, show it fail, and record the output. Do not commit the copies.
- [x] 1.7 Run `bundle exec rubocop` on the new and edited spec files. Add an exclusion to `.rubocop.yml` (with a comment) only for a cop that a new file fails.
- [x] 1.8 Run `bundle exec rspec`. The failures are exactly the 9 red examples (4 pin-check, 3 Dependabot, workflows pin every action, pinact lint); the other 3 new examples are green on arrival. Save the output for the PR description. The owner closes the guard and commits the red step.

## 2. Implementation

Guard closed. No edits under `spec/` or `features/`.

- [x] 2.1 `bin/check-action-pins`: `cp` from `../greeter-cli/bin/check-action-pins`, `chmod +x`, then add `MAJOR_ONLY = ['aws-actions/setup-sam'].freeze`, a `MAJOR_COMMENT = /\A#\s*v\d+(?:\s|\z)/` pattern accepted only for an action in that list, and an update to the header comment saying so (design.md). `diff` against greeter-cli's copy shows only those additions. If RuboCop flags it, exclude it in `.rubocop.yml`. Verify `spec/bin/check_action_pins_spec.rb` is green.
- [x] 2.2 `.github/dependabot.yml` from greeter-cli's, with the comment adapted to `gate.yml@` and `acceptance_ref` in `cd.yml`, and `ignore` `greeterhq/greeter-acceptance*` on `github-actions`. Verify `spec/workflows/dependabot_config_spec.rb` is green.
- [x] 2.3 `ci.yml` `lint` job: after the existing steps, add `actions/setup-go@v6` with `go-version: stable`, "Install pinact" (`go install github.com/suzuki-shunsuke/pinact/v5/cmd/pinact@v5.0.2` and `echo "$(go env GOPATH)/bin" >> "$GITHUB_PATH"`) and "Lint action pins" (`pinact run --fix=false --no-api -e '^greeterhq/greeter-acceptance/'`), all by tag. Verify the pinact lint example is green and the lint-order example in `cd_workflow_spec.rb` still passes.
- [x] 2.4 Confirm the `security` job, `bin/security-scan` and `cd.yml` are unchanged by this group (`git diff` shows no change), and the Security Test and release-dispatch examples are green.
- [x] 2.5 Owner step: run `pinact run -e '^greeterhq/greeter-acceptance/'` (with API access) over `.github/workflows/`. Review the diff: every `uses:` outside greeter-acceptance is a 40-character SHA, the k6 and ZAP pins and the image digest are unchanged, and the gate stays `@v0.2.2`. Then the agent runs `ruby bin/check-action-pins .github/workflows/*.yml`. If it rejects any comment (for example `# v0`), report the file, line and comment as printed, then stop; do not edit a SHA or comment. Otherwise verify it exits 0, `pinact run --check` exits 0, `bin/check-acceptance-ref` passes and "Workflows in this repo pin every action" is green.
- [x] 2.6 `.github/actionlint.yaml`: change the four patterns to end at `actions/create-github-app-token@` and update the header comment. If `actionlint` is installed, run it on all four workflows and report the result, otherwise say it was not run.
- [x] 2.7 `.talismanrc`: after 2.5, recompute the checksums for the edited tracked files that have an entry (`ci.yml`, `cd.yml`, `slo-report.yml`, `smoke-prod.yml`, `actionlint.yaml`, `cd_workflow_spec.rb`, `README.md`, `.rubocop.yml` if changed). Run `talisman --githook pre-commit` if installed and report that it scans staged changes only.
- [x] 2.8 README: a short note on the Security Test job, Dependabot and the pinning rule (`pinact run` to pin, `vX.Y.Z` for greeter-acceptance reusable workflows). Verify the commands in it run as written.

## 3. Verify and docs

- [x] 3.1 `bundle exec rspec` is green (the trace check confirms each new scenario has exactly one tagged example). `git diff --stat -- lib lambda_function.rb config.ru openapi.yaml infra bin/security-scan` is empty.
- [x] 3.2 `bundle exec cucumber` is green (unchanged).
- [x] 3.3 `bundle exec rubocop` is clean.
- [x] 3.4 `sam validate --lint -t infra/template.yaml`; if `sam` is not found, report that and carry on.
- [x] 3.5 `bundle exec bundle-audit update` then `check` on the committed `Gemfile.lock`: no advisories, or each finding is shown to the owner.
- [x] 3.6 `openspec validate add-dependency-scanning --strict --no-interactive` passes; after archive, `openspec validate --all --strict --no-interactive` passes with the written Purpose in the main spec.
- [x] 3.7 Owner check after merge: the repository's Dependabot page lists both ecosystems, and the first Dependabot PR's `contract` job has `PACT_BROKER_READ_TOKEN` (a Dependabot secret the owner adds) and `vars.PACT_BROKER_BASE_URL`.
  - Evidence (PR #52 merged as d0fe874): main CI after merge succeeded, https://github.com/greeterhq/greeter-http/actions/runs/48077036128. `.github/dependabot.yml` is tracked on main. `bin/check-action-pins .github/workflows/*.yml` exits 0. Dependabot opened PRs #53 to #59, labelled `dependencies`. The Dependabot secret `PACT_BROKER_READ_TOKEN` is listed.
- [x] 3.8 PR description records: the red output from 1.8, the mutation proofs from 1.6, the pinact result (count of references pinned, `pinact run --check` exit code, `bin/check-action-pins` exit code) and the URLs of the first green CI runs (pull_request and push).
  - Evidence: the PR #52 description records the red output, the mutation proofs, the pinact result and the first green CI runs: push https://github.com/greeterhq/greeter-http/actions/runs/48075066256 and pull_request https://github.com/greeterhq/greeter-http/actions/runs/48075153979.

## Workflow follow-up

- Archive after review. The delta has a `## Purpose`, so the main spec needs no placeholder.
- Phase 9: F1 (`bundle-audit update` failure only warns) and F2 (verify CI conclusions in `cd.yml`), design.md.
