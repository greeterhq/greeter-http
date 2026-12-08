# Proposal

## Why

greeter-core and greeter-cli fail CI on a known gem advisory, pin every GitHub
Action to a commit SHA, and have Dependabot update both. greeter-http has part of
that. Its `Security Test` job runs bundle-audit through `bin/security-scan`
(STRICT=1), but every third-party action in `ci.yml`, `cd.yml` (except the ZAP and
k6 jobs), `smoke-prod.yml` and `slo-report.yml` is a movable tag, nothing opens
update PRs, and no spec ties the release dispatch to `Security Test`.

The release path is gated only by job order. `cd.yml` runs on a
`repository_dispatch` of type `deploy-release`. `ci.yml`'s `release` job sends it
as its last step, and that job `needs: security`, so a failed `Security Test`
stops the dispatch in a normal run. No spec says so, so a change to the job order
would go unnoticed. The unpinned actions run with real credentials:
`softprops/action-gh-release` (`contents: write`),
`aws-actions/configure-aws-credentials` (the AWS deploy role, dev and prod) and
`actions/create-github-app-token` (the App private key).

## What Changes

- Keep the `Security Test` job, `needs: lint`, and `bin/security-scan` with
  `STRICT=1` (bundle-audit, cfn-lint, checkov). `Gemfile.lock` is tracked. Add a
  spec that the job has no `--ignore`, no `continue-on-error`, no `if:` and no
  `${{` in `run:`, and that no bundler-audit ignore file is tracked.
- Specify the release gate as today's job order gives it: only the `release` job
  sends the `deploy-release` dispatch, and it needs `Security Test`. `cd.yml`
  changes only by its action pins. Checking CI conclusions inside `cd.yml` is a
  Phase 9 follow-up (design.md, accepted risks S2 and S4).
- New `.github/dependabot.yml` for `bundler` and `github-actions`: weekly, minor
  and patch grouped, label `dependencies`, and `ignore` of
  `greeterhq/greeter-acceptance*` on `github-actions`.
- Copy `bin/check-action-pins` from greeter-cli with one addition: a `MAJOR_ONLY`
  list (`aws-actions/setup-sam`, which publishes only major tags) whose comment may
  be `# vN`. Every other action still needs an exact `vX.Y.Z` comment. Fixture specs
  included.
- Pin every action in `ci.yml`, `cd.yml`, `smoke-prod.yml` and `slo-report.yml` to
  a 40-character SHA with the exact tag in a comment. The owner runs pinact; no
  SHA is written by hand. `greeterhq/greeter-acceptance` reusable workflows stay
  on a `vX.Y.Z` suite tag. The ZAP job's SHA pins and image digest stay.
- Add to the `lint` job: `actions/setup-go@v6` (`go-version: stable`), install
  pinact v5.0.2, add `$(go env GOPATH)/bin` to `$GITHUB_PATH`, then
  `pinact run --fix=false --no-api -e '^greeterhq/greeter-acceptance/'`.
- Change the existing examples that find or compare an action by its tag so they
  match the action name (`ci_workflow_spec.rb` lines 162, 186, 287, 295, 316;
  `cd_workflow_spec.rb` line 349; `smoke_prod_workflow_spec.rb` lines 128, 131).
  `GATE_USES` in `cd_workflow_spec.rb` stays on its suite tag.
- Follow-on edits that pinning forces: `.github/actionlint.yaml` patterns that end
  in `@v3`, `.talismanrc` checksums, and a short README note.

## Non-goals

- No change to `lib/`, `app.rb`, `openapi.yaml`, `infra/template.yaml` or the HTTP
  contract. greeter-core is not affected; nothing in `Greeter::Core` is read,
  reopened or changed. Repo touched: greeter-http only (greeter-cli is read only).
- No change to `bin/security-scan` or the `Security Test` job's steps and `needs`.
  No change to `cd.yml` other than action pins.
- No new job, script, token, secret or permission.
- No change to the acceptance gate, k6, ZAP or Pact jobs beyond pinning actions.
- No docker ecosystem in Dependabot (the pact-cli and ZAP image digests stay as
  they are) and no auto-merge of Dependabot PRs.
- No SHA or pinact comment is written or edited by hand, and the agent does not
  run pinact.

## Capabilities

### New Capabilities
- `dependency-scanning`: CI fails on known gem advisories, the release dispatch
  follows a passing Security Test, every GitHub Action is pinned, and Dependabot
  keeps gems and actions current. Flat path, as the other capabilities here.

### Modified Capabilities

None.

## Impact

- `.github/workflows/ci.yml`, `cd.yml`, `smoke-prod.yml`, `slo-report.yml`: pinned
  actions; `ci.yml` `lint` gains the pinact steps.
- New: `.github/dependabot.yml`, `bin/check-action-pins`.
- `.github/actionlint.yaml`, `.talismanrc`, `README.md`; `.rubocop.yml` only if a
  new file fails a cop.
- New specs and fixtures under `spec/`; edited lines in three existing workflow specs.
- No runtime or API change.
