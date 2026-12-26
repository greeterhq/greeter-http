# Tasks

No task runs a command that reaches AWS, `sam`, `gh`, or `terraform init`,
`plan`, `apply` or `import` against a backend. The agent does not commit, edit
`.talismanrc` or run `pinact`. Writing under `spec/` needs the user to open the
test guard first (`tests-open`, valid 240 minutes). No file that starts
`apply.yml` is touched. Every command's output goes to a file under `/tmp` and is
read from there. `spec/trace_check_spec.rb` fails until group 1 is done; that is
expected.

## 1. Red tests

The user opens the test guard first. Files: `spec/docs/greeter_core_api_spec.rb`,
`spec/support/greeter_core_api_check.rb`, `spec/fixtures/greeter_core_api/`,
`spec/contracts/core_ports_spec.rb`, `spec/workflows/cd_terraform_deploy_spec.rb`,
`spec/fixtures/cd_gate/bin/` (stubs), `spec/workflows/drift_workflow_spec.rb`,
`spec/fixtures/drift/bin/terraform` and
`spec/docs/policy_on_pull_request_runbook_spec.rb`. Each tagged example uses
`requirement:` and `scenario:` as adjacent string literals. Show each red example
failing for the right reason (an expectation failure or a NameError, not a syntax
error). Examples that already pass are named below.

- [x] 1.1 `spec/support/greeter_core_api_check.rb` (D1): `GreeterCoreApiCheck`
  with the lockfile version, the version mismatches of a text, and the documented
  constants (headings only; each name matched against
  `\AGreeter::Core(::[A-Z][A-Za-z]*)*\z` before `Object.const_get`). The check
  fails when the text has no `X.Y.Z` token, and when a `###` heading starts with
  `Greeter::Core` but does not match the pattern: the failure names that heading
  and the check never skips it (design.md D1, R4, R8).
- [x] 1.2 `spec/docs/greeter_core_api_spec.rb` and the fixture
  `spec/fixtures/greeter_core_api/older_version.md`: three tagged examples,
  `requirement: 'the-greeter-core-api-description-names-the-locked-version'` and
  the scenarios `the-versions-in-the-file-equal-the-lockfile-version` (red),
  `a-fixture-text-with-an-older-version-is-reported` and
  `every-documented-constant-exists-in-the-installed-gem` (red, because
  `Greeter::Core::VERSION` is not a heading yet). Already green before the
  implementation: `a-fixture-text-with-an-older-version-is-reported`.
  Also add two untagged design examples, with no `requirement:` or `scenario:`
  tag and fixtures `no_version.md` and `bad_heading.md`, both already green before
  the implementation: E1, a text with no `X.Y.Z` token fails the check; E2, a
  text with the heading ``### `Greeter::Core::lower_case` `` fails the check, the
  failure names that heading, and no `const_get` runs for it (design.md D1).
- [x] 1.3 In `spec/contracts/core_ports_spec.rb`, change "greeter-core 0.1.2" in
  the comment at the top so that it names no version ("greeter-core ships test
  doubles ..."). Comment only.
- [x] 1.4 `spec/fixtures/cd_gate/bin/`: stub `terraform` (`show -json` prints
  `{}`) and a way to stub `bin/tf-plan-check` in the work directory (text from
  `FAKE_GATE_TEXT`, code from `FAKE_GATE_EXIT`), sealed as in `run_smoke`:
  `unsetenv_others`, PATH the stubs then `/usr/bin:/bin`, temporary HOME,
  `GITHUB_WORKSPACE`, `GITHUB_STEP_SUMMARY`, no AWS or GitHub variables.
- [x] 1.5 In `spec/workflows/cd_terraform_deploy_spec.rb`, add three tagged
  examples, each looping over `deploy-stage`, `restore-stage`, `deploy-prod`:
  `requirement: 'the-plan-gate-summary-fence-is-longer-than-any-backtick-run'` with
  `gate-text-without-backticks-gets-a-three-backtick-fence` (already green before
  the implementation),
  `a-backtick-run-in-the-gate-text-gets-a-longer-fence` (red) and
  `a-refused-plan-still-writes-the-complete-block` (red; the text has a run of
  three backticks and the gate exits 1).
- [x] 1.6 In the same file, replace the untagged example "writes the gate output
  into the job summary inside a fenced code block" (it counts literal ``` in the
  step body and fails after D3) by the two untagged checks of design.md D5, which
  still protect S3: structure (defines `fence_for`, no `tee -a
  "$GITHUB_STEP_SUMMARY"`, no literal three backticks) and behaviour (injected
  Markdown stays inside one block with a six-backtick fence). Update the header
  comment of the file if it names the old check. No tag on either example.
  A third untagged example checks F3: gate text with no final newline still gets
  its closing fence on a line of its own (red).
- [x] 1.7 Extend `spec/fixtures/drift/bin/terraform` so that an exit 2 plan can
  print the addresses and `Plan:` line chosen by `FAKE_PLAN_TEXT` (the existing
  default stays), and in `spec/workflows/drift_workflow_spec.rb` add two tagged
  examples, `requirement: 'the-drift-summary-fence-is-longer-than-any-backtick-run'`
  with `addresses-without-backticks-get-a-three-backtick-fence` (already green
  before the implementation)
  and `an-address-with-a-backtick-run-gets-a-longer-fence` (red). Existing
  examples keep their tags.
- [x] 1.8 In `spec/docs/policy_on_pull_request_runbook_spec.rb`, add one tagged
  example, `requirement: 'the-runbook-explains-a-policy-denial'`,
  `scenario: 'the-section-says-what-policy-error-means'`: the sentence names
  "could not run" and "no valid result", keeps "re-run" once and the maintainer,
  and neither the sentence nor the section contains "did not run on the runner".
  Red now. The four other scenarios keep their examples unchanged.
- [x] 1.9 Run the new and changed files with
  `env -u APPLY_WORKFLOW -u GREETER_BASE_URL -u DYNAMODB_ENDPOINT -u CI_WORKFLOW bundle exec rspec <files>`
  into a file under `/tmp`, and record which examples are red and which pass.

## 2. Implementation

- [x] 2.1 `vendor/greeter-core-api.md`: change both `0.1.2` to `0.1.3` and add the
  "## Version" section with the entry for `Greeter::Core::VERSION` (D1). Keep all
  other text. No version number in the entry.
- [x] 2.2 `.github/workflows/cd.yml`: rewrite the three "Gate the plan (release
  mode)" steps as in D3: `fence_for` inside the step, `tee` to
  `${GITHUB_WORKSPACE}/tmp/gate-<env>.txt`, newline guard, the summary block also
  on failure, `exit "${gate}"`. Keep `set -o pipefail`, the `terraform show` line
  and the headings. Change no other step and no `uses:`.
- [x] 2.3 `.github/workflows/drift.yml`: in the exit code 2 branch of "Plan for
  drift", write the addresses and the `Plan:` line to
  `tmp/drift-${ENVIRONMENT}-addresses.txt`, then fence that file with a
  `fence_for` defined in the step (D4). Keep `planned=true`, the exit codes, the
  log and the other summary texts.
- [x] 2.4 `docs/runbooks/adopt-terraform.md`, section "Policy on pull request":
  replace the end of the `policy: error` sentence with "because the policy check
  could not run, or it left no valid result" (D6). Keep the advice to re-run once
  and then tell the maintainer. No other line changes.

## 3. Verify and docs

- [x] 3.1 Run the full suite into a file under `/tmp` and read the file:
  `env -u APPLY_WORKFLOW -u GREETER_BASE_URL -u DYNAMODB_ENDPOINT -u CI_WORKFLOW bundle exec rspec`.
  Do not read the full-suite hook output. `spec/trace_check_spec.rb` passes now.
- [x] 3.2 `bundle exec rubocop` on the changed Ruby files, and the full
  `bundle exec cucumber`, each with output to a file under `/tmp`. `sam validate`
  is not run because SAM was removed.
- [x] 3.3 `grep` the three summary steps and the drift branch for a literal run of
  three backticks (none left), and `git diff --stat` shows only the files named in
  proposal.md Impact, and no `apply.yml`, `plan.yml`, `bin/` or `infra/` path.
- [x] 3.4 `openspec validate docs-follow-ups --strict --no-interactive`, output to
  a file under `/tmp`.
- [x] 3.5 Report the result. Do not commit; the user reviews first.
