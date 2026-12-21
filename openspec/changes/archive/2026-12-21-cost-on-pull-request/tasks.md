## 1. Red tests

Write every test below first and show each one red for the right reason (a
missing file, a `NameError` or an expectation failure, not a syntax error).
Do not edit an existing file under `spec/` or `features/` to make a test pass.
The test guard protects `spec/` and `features/`: the user opens it for this
step in their own terminal, and the agent does not touch the flag file.

Each example carries the RSpec metadata `requirement:` and `scenario:` with the
slugs below (the form `spec/workflows/security_ci_spec.rb` uses), one example
per scenario. Requirement slugs:

- `r1` = `the-cost-workflow-runs-on-pull-requests-with-least-privilege-and-no-aws-access`
- `r2` = `the-infracost-token-is-checked-in-one-step-and-passed-in-one-other`
- `r3` = `no-workflow-uses-pull-request-target-secrets-inherit-or-tojson-secrets`
- `r4` = `infracost-yml-lists-exactly-the-stage-and-prod-projects`
- `r5` = `every-action-in-cost-yml-is-pinned-and-the-infracost-pins-are-exact`
- `r6` = `the-runbook-turns-on-cost-on-pull-request`

Every test has no network access, no AWS, no GitHub and no Docker. Steps that
run a script body run sealed as `spec/support/plan_step_runner.rb` does:
`unsetenv_others`, a `PATH` of `/usr/bin:/bin`, a temporary `HOME` and
workspace, a temporary `GITHUB_OUTPUT` file, and only the step's own `env`.
Steps are found by name, never by position alone.

- [x] 1.1 `spec/workflows/cost_workflow_spec.rb`, with the new support files
  `spec/support/cost_workflow.rb` (loads `cost.yml`, finds the job and steps,
  runs the check step sealed) and `spec/support/cost_checks.rb` (the checks that
  run on text and fixtures: forbidden forms, token mentions, pins, the
  `infracost.yml` shape). Neither edits `plan_workflow.rb` or
  `plan_step_runner.rb`.
  - `r1` / `trigger-permissions-and-job`
  - `r1` / `the-job-has-no-aws-access` (S2: the `AWS_`, `TF_VAR_`, `GIT_`
    pattern list is one constant; checks `permissions`, `uses`, `environment`
    and `env` at all three levels, and the text of the file)
  - `r1` / `base-and-head-are-checked-out-without-credentials-and-the-root-is-scanned`
- [x] 1.2 `spec/workflows/cost_token_spec.rb` (uses the support file of 1.1).
  - `r2` / `the-check-step-has-only-the-comparison-in-its-env`
  - `r2` / `an-empty-token-writes-a-fixed-notice-and-the-job-passes` (S4: exact
    stdout line, exact `GITHUB_OUTPUT`, empty stderr)
  - `r2` / `only-the-word-true-counts-as-a-token` (`true`, empty, unset,
    `True`, `1`, `yes`)
  - `r2` / `the-diff-step-runs-only-when-the-token-is-present` (S5: `with` has
    exactly `api-key`, `version`, `base-path` and `head-path`; a fixture with an
    extra `github-token` or `repo-url` key must fail)
  - `r2` / `the-token-is-named-in-two-places-only` (S7: parsed YAML of every
    file under `.github/workflows`; the match is case-insensitive and covers
    the `secrets['…']` form; two inline fixtures, one lower-case dot form and
    one bracket form, must be counted)
- [x] 1.3 `spec/workflows/workflow_secret_use_spec.rb`.
  - `r3` / `no-workflow-uses-a-forbidden-form`
  - `r3` / `the-check-catches-each-form` (four inline fixture workflows, one
    each for `pull_request_target`, `secrets: inherit`, `toJson( secrets )` and
    `SECRETS [ 'Any_Key' ]`, and one clean one; D12)
- [x] 1.4 `spec/infra/infracost_config_spec.rb`.
  - `r4` / `the-file-lists-the-two-projects`
  - `r4` / `nested-keys-are-spelled-as-infracost-reads-them` (the `terrafrom`,
    `var_file` and `terraform_var_files` fixtures are inline strings)
  - `r4` / `nothing-else-is-costed`
- [x] 1.5 `spec/docs/cost_on_pull_request_runbook_spec.rb`. It reads
  `docs/runbooks/adopt-terraform.md` as text, as
  `spec/docs/plan_on_pull_request_runbook_spec.rb` does, with its own copies of
  the small helpers.
  - `r1` / `infracost-is-not-a-required-check`
  - `r6` / `the-steps-are-in-order`
  - `r6` / `each-step-has-a-check-and-a-recovery`
  - `r6` / `the-token-never-appears-in-the-section`
  - `r6` / `the-section-says-which-changes-need-review` (S1, S5, S6: the
    three paths, the container holding the token, and the
    `gh api repos/greeterhq/greeter-http/actions/permissions/workflow` check
    with `can_approve_pull_request_reviews` false)
- [x] 1.6 `spec/workflows/cost_pins_spec.rb`. It runs `bin/check-action-pins`
  as a subprocess on `.github/workflows/cost.yml`.
  - `r5` / `check-action-pins-passes-on-cost-yml`
  - `r5` / `the-action-sha-and-the-image-digest-are-exact` (S3)
  - `r5` / `a-moved-pin-fails-the-check` (S3: four inline fixture steps)
- [x] 1.7 Run the six new spec files and show each example red for the right
  reason (a missing `cost.yml`, `infracost.yml` or section). Run
  `bundle exec rubocop` on them.

## 2. Implementation

The agent writes only the files named here. It does not edit `plan.yml`,
`cd.yml`, `drift.yml`, `ci.yml`, anything under `bin/` or `policy/`, the shared
root or the greeter-http root, and it does not run `gh`, `aws`, `terraform`,
`sam` or `pinact`.

- [x] 2.1 Write `.github/workflows/cost.yml` as in design.md, "Workflow
  outline", with the pins of design.md D3. Covers S2 (no AWS access), S3 (exact
  pins), S4 (fixed notice) and S5 (the diff step's `with` has only `api-key`,
  `version`, `base-path` and `head-path`). The `run` body holds no `${{`. Make
  1.1, 1.2 and 1.6 pass.
- [x] 2.2 Write `infracost.yml` at the repository root as in design.md. Make
  1.4 pass. Run `bin/check-action-pins .github/workflows/cost.yml` and expect
  exit 0 with no output.
- [x] 2.3 Add the section "Cost on pull request" to
  `docs/runbooks/adopt-terraform.md`, after "Plan on pull request", with three
  numbered steps, each with `Check:` and `If it fails:`. Covers S1.
  1. Create a CLI v2 token named `greeter-http-ci` in Infracost Cloud
     (Organization settings, CLI tokens, Create CLI v2 tokens) and run
     `gh secret set INFRACOST_CLI_AUTHENTICATION_TOKEN --repo greeterhq/greeter-http`
     with no `--body`, pasting the value at the prompt. Check:
     `gh secret list --repo greeterhq/greeter-http` shows the name. If it
     fails: the token must be a CLI v2 token, not an `ico-` v0.1 key.
  2. Open a test pull request that changes only a comment line in
     `infra/terraform/greeter-http/main.tf`. Check: the `Infracost` check
     passes, and one comment shows a project for `greeter-http-stage` and one
     for `greeter-http-prod`. State that `Infracost` is not a required check.
     If it fails: a job summary with the notice means the secret is empty (a
     fork or Dependabot pull request is expected to show it; a pull request from
     a branch of this repository means the secret is not set).
  3. Revoke and rotate: revoke `greeter-http-ci` in Infracost Cloud, create a
     new token with the same name, set the secret again as in step 1, and
     re-run the check on an open pull request. Check: the check passes and the
     comment updates. If it fails: set the secret again; the old token is
     revoked and cannot be used.
  Add the warning of S1, S5 and S6 before the steps: a branch of this
  repository can change `cost.yml` and read the token, the token is revocable,
  and a reviewer reads any change under `.github/workflows/`, to
  `infracost.yml` and under `infra/terraform/` before approving it, because
  Infracost evaluates the head's Terraform in a container that holds the token.
  Tell the user to read `gh api repos/greeterhq/greeter-http/actions/permissions/workflow`
  and expect `can_approve_pull_request_reviews` false and
  `default_workflow_permissions` read. The agent does not run that command.
  Make 1.5 pass.
- [x] 2.4 Run the six new spec files and show each green.

## 3. Verify and docs

- [x] 3.1 `bundle exec rspec` (the whole suite) and `bundle exec cucumber`
  pass. Do not read the full-suite hook output; read the exit code and the
  summary line.
- [x] 3.2 `bundle exec rubocop` is clean.
- [x] 3.3 `bin/check-action-pins .github/workflows/*.yml` exits 0.
- [x] 3.4 `git diff --stat main` shows only `.github/workflows/cost.yml`,
  `infracost.yml`, `docs/runbooks/adopt-terraform.md`, the files of group 1 and
  this change's directory.
- [x] 3.5 `openspec validate cost-on-pull-request --strict` passes.
- [ ] 3.6 User, after the merge: follow the runbook section "Cost on pull
  request" (create the token, set the secret, open the test pull request). The
  agent does not run these steps. The first test pull request is also the
  check of design.md D1 (the variables without a default) and D8 (the module
  repository is public).
- [ ] 3.7 Archive the change with `openspec archive cost-on-pull-request` once
  it has merged, and keep the later change `policy-on-pull-request` as the
  next one.
