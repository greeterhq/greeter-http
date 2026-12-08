## Context

greeter-http moves to the dependency-scanning standard that greeter-core and
greeter-cli reached in their own `add-dependency-scanning` changes. Read, not
edited: `greeter-cli/openspec/specs/tooling/dependency-scanning/spec.md`,
`bin/check-action-pins`, `.github/dependabot.yml`, the `lint` job of `ci.yml`,
`spec/workflows/security_ci_spec.rb`, `dependabot_config_spec.rb`,
`spec/unit/bin/check_action_pins_spec.rb`, `spec/security/advisory_scan_spec.rb`
and the fixtures (`spec/fixtures/action_pins/`, `spec/fixtures/advisory/`).
`lib/`, `lambda_function.rb`, `config.ru`, `openapi.yaml` and `infra/` do not change.
`cd.yml` changes only by its action pins. `bin/security-scan` does not change.

Observed today in this repo:
- `Security Test` (`ci.yml`, job key `security`, `needs: lint`) runs Brakeman,
  `ruby bin/iam-check` and `./bin/security-scan` with `STRICT: "1"`. The script runs
  `bundle exec bundle-audit update` (`|| printf WARN`, see follow-up F1) then
  `bundle exec bundle-audit check`, then cfn-lint and checkov. `Gemfile.lock` is
  tracked. The job has no `if:`, no `continue-on-error` and no `${{` in `run:`.
- `lint` has `if: github.event_name != 'repository_dispatch'`; no job needs
  `Security Test` except `release`.
- Unpinned `uses:` (tags `@v5`, `@v1`, `@v6`, `@v3`, `@v2`, `@v4`, `@v7`, `@v0`)
  are in `ci.yml` (all jobs), `cd.yml` (deploy, gate-adjacent and announce jobs) and
  `smoke-prod.yml`. Already pinned by SHA with an exact tag comment: the k6
  and ZAP jobs in `cd.yml`, and all four steps of `slo-report.yml`.
  `cd.yml` calls `greeterhq/greeter-acceptance/.github/workflows/gate.yml@v0.2.2`.
- `actionlint.yaml` ignores two messages per file with patterns ending in
  `actions/create-github-app-token@v3`.

## Decisions

### Capability and what is reused
One new capability `dependency-scanning` at a flat path (the other specs here are
flat; greeter-cli's `tooling/` level is not copied). It reuses greeter-cli's advisory,
pin and Dependabot requirements. It does not reuse greeter-core's "zero runtime
dependencies" (greeter-http has runtime gems). Differences from greeter-cli's wording:

| greeter-cli | greeter-http | Why |
|---|---|---|
| Job runs `bundle exec bundle-audit update` and `check` itself | Job runs `./bin/security-scan` (STRICT=1), which runs both | The job and script are kept as they are. The script is read as part of the job. |
| `.bundler-audit.yml` not mentioned | Spec asserts it is not tracked | bundler-audit reads an ignore list from that file, which would be a bypass with no `--ignore` flag. |
| `cd.yml` on `workflow_run` of `CI`, gated by `conclusion == 'success'` | `cd.yml` on `repository_dispatch` `deploy-release`; the requirement is about the `release` job in `ci.yml` | The release path differs (next section). |
| Specs in `spec/unit/bin/` | `spec/bin/` | This repo's layout. |

### How the deploy-release dispatch is gated today
1. `ci.yml` job `release` runs only when `startsWith(github.ref, 'refs/tags/v')` and
   `needs: [perf, functional, spec-gate, security]`, with the default `success()`
   condition. A failed `Security Test` skips `release`.
2. The last step of `release`, "Trigger CD to deploy this release", sends
   `repository_dispatch` `deploy-release` with `client_payload.tag`, using
   `secrets.CD_DISPATCH_TOKEN || secrets.GITHUB_TOKEN`. It is the only step in
   `ci.yml` and `cd.yml` that sends it.
3. `cd.yml` triggers only on that event. Its `resolve` job reads the tag from env,
   checks `^v[0-9]+\.[0-9]+\.[0-9]+$` and resolves the commit with
   `gh api repos/.../commits/<tag>`. It does not look at any CI run.
4. The deploy jobs run `gh release download <tag>` and verify the sha256. So
   deployment needs a release asset for the tag.

The gate is the order of jobs in `ci.yml`, not a check in `cd.yml`. The spec records
exactly that and nothing more: only the `release` job sends the dispatch, it runs
for `v*` tags, it needs `Security Test`, and `cd.yml` starts only from that
dispatch. Decided: no job is added to `cd.yml`. The two gaps this leaves are
accepted risks S2 and S4 below, with a Phase 9 follow-up (F2).

### `bin/check-action-pins`
Copied from greeter-cli (stdlib only, executable) with one deliberate difference, so
it is no longer an unchanged copy. `aws-actions/setup-sam` publishes only major tags
(v0, v1, v2, v3; no `vX.Y.Z`), so pinact pins it with the comment `# v2`, which
greeter-cli's script would reject. The script gains a constant
`MAJOR_ONLY = ['aws-actions/setup-sam'].freeze` and a pattern
`MAJOR_COMMENT = /\A#\s*v\d+(?:\s|\z)/` that is accepted only for an action named in
that list. Every other action still needs an exact `vX.Y.Z` comment, and the header
comment says so. greeter-cli differs because it uses no major-only action. The rest
of the file is unchanged, and the diff against greeter-cli's copy is only this
addition (task 2.1 checks that). The list is exact-name, not a prefix, so a new
major-only action needs a reviewed edit to the list. If RuboCop flags it, exclude it
in `.rubocop.yml` (`bin/` already exempts it from `Style/FormatStringToken`).
`.gitignore` here does not ignore `bin/`, so no allow-list line. Limit: offline it
cannot check that the comment tag resolves to the SHA.

### Lint job
After checkout and setup-ruby, add by tag (pinact pins them):
```yaml
- uses: actions/setup-go@v6
  with:
    go-version: stable
- name: Install pinact
  run: |
    go install github.com/suzuki-shunsuke/pinact/v5/cmd/pinact@v5.0.2
    echo "$(go env GOPATH)/bin" >> "$GITHUB_PATH"
- name: Lint action pins
  run: pinact run --fix=false --no-api -e '^greeterhq/greeter-acceptance/'
```
The existing "Check the acceptance suite pin" step stays. `cd_workflow_spec.rb` checks
that `bin/check-acceptance-ref` runs after RuboCop in `lint`; the new steps go after
both so that order holds.

### Pinning is the owner's step
The agent writes no SHA, edits no pinact comment and does not run pinact. The owner
runs `pinact run -e '^greeterhq/greeter-acceptance/'` (with API access) over
`.github/workflows/`. Until then "Workflows in this repo pin every action" and the
CI `lint` step are red by design.

`aws-actions/setup-sam` is expected to come out as `# v2` and is accepted (see
above). If, after that run, `bin/check-action-pins` rejects any other comment (for
example `# v0` or `# v5`, which are not exact `vX.Y.Z`;
`oasdiff/oasdiff-action/breaking@v0` is the likeliest), the agent reports the file, line and comment as the script prints
them, and stops. It does not edit the SHA or the comment. The owner decides the fix.

Existing pins in `cd.yml` (k6, ZAP, checkout, setup-ruby) and `slo-report.yml` keep
their SHAs. `gate.yml@v0.2.2` stays, and `bin/check-acceptance-ref` still passes. The
`suite-tags` ruleset on greeter-acceptance protects `v*` tags (stated by the owner;
not re-verified).

### Existing specs that find or compare an action by its tag
Changed in the red step, to match the action name (`uses` up to `@`) so the examples
stay green before and after pinning. Name plus a 40-character SHA is not used,
because it would be red until pinact runs.

| File:line | Today | After |
|---|---|---|
| `ci_workflow_spec.rb:162`, `:186` | `find_step(..., uses: 'actions/create-github-app-token@v3')` | action name |
| `ci_workflow_spec.rb:287`, `:316` | `uses: 'oasdiff/oasdiff-action/breaking@v0'` | action name |
| `ci_workflow_spec.rb:295` | `uses: 'actions/checkout@v5'` | action name |
| `cd_workflow_spec.rb:349` | `eq('actions/create-github-app-token@v3')` | starts with `actions/create-github-app-token@` |
| `smoke_prod_workflow_spec.rb:128`, `:131` | `eq('actions/checkout@v5')`, `eq('ruby/setup-ruby@v1')` | starts with `actions/checkout@`, `ruby/setup-ruby@` |

`GATE_USES` (`cd_workflow_spec.rb:23`) stays on `...gate.yml@v0.2.2`. The
implementer reads how `find_step` matches before choosing the form. These checks
no longer assert the major version; the pin check and the tag comment now carry
that. `grep -rn "@v[0-9]" spec --include=*.rb` afterwards lists only `GATE_USES` and
fixture text.

### Other files pinning touches
- `.github/actionlint.yaml`: after pinning, actionlint's messages end in the SHA, not
  `@v3`, so the four patterns (two per file) stop matching. Change each to end at
  `actions/create-github-app-token@` and update the header comment. This is config,
  not a spec, so it is done in the implementation step.
- `.talismanrc` has checksums for `ci.yml`, `cd.yml`, `slo-report.yml`,
  `smoke-prod.yml`, `actionlint.yaml`, `cd_workflow_spec.rb`, `README.md` and
  `.rubocop.yml`; they go stale after the edits and again after pinact. Recompute
  once, after the owner's pinact run.
- `.rubocop.yml`: the cops that usually hit new spec files are already off here.
  Add an exclusion only if a new file fails a cop, with a comment.

### Dependabot
Same file as greeter-cli (bundler and github-actions; `/`; weekly; label
`dependencies`; group `minor-and-patch`; `ignore` `greeterhq/greeter-acceptance*` on
`github-actions` only). The comment names `gate.yml@vX.Y.Z` and `acceptance_ref` in
`cd.yml`, which `bin/check-acceptance-ref` ties together. Dependabot would
otherwise bump `gate.yml@` and leave `acceptance_ref`, failing `lint` on that PR.
For `github-actions` it reads the `# vX.Y.Z` comment and rewrites SHA and comment.

### What Dependabot pull requests need
Dependabot-triggered runs get a read-only `GITHUB_TOKEN` and only Dependabot
secrets, not repository secrets. They do receive repository variables (`vars`), so
`PACT_BROKER_BASE_URL` resolves. Only the secret needed a Dependabot copy, and the
owner has set `PACT_BROKER_READ_TOKEN` as a Dependabot secret; the only task is an
owner check after merge. The jobs below run
on `pull_request` in `ci.yml` (the other workflows have no `pull_request` trigger:
`cd.yml` is `repository_dispatch`, `smoke-prod.yml` is `schedule` and `workflow_run`,
`slo-report.yml` is `schedule`), read from the workflow files.

| Job (name) | Runs on a PR | Secrets read | Variables read | Environment |
|---|---|---|---|---|
| `lint` (Linting) | yes | none | none | none |
| `security` (Security Test) | yes | none | none | none |
| `perf` (Performance Test) | yes | none | none | none |
| `functional` (Functional Test) | yes | none | none | none |
| `contract` (Contract Test) | yes | `PACT_BROKER_READ_TOKEN` | `PACT_BROKER_BASE_URL` | none |
| `api-diff` (OpenAPI diff) | yes | none | none | none |
| `spec-gate` (OpenSpec) | yes | none | none | none |

Not run on a PR: `contract-publish` (main only; `PACT_BROKER_TOKEN`, environment
`pact-broker`), `notify-docs` (main and schedule; `DISPATCH_APP_PRIVATE_KEY`,
`vars.DISPATCH_APP_CLIENT_ID`), `release` (`v*` tags; `CD_DISPATCH_TOKEN`,
`GITHUB_TOKEN`) and `bump-core` (dispatch). So `PACT_BROKER_READ_TOKEN` is the only
secret a Dependabot PR needs. The steps use the run's own `github.token` implicitly
(checkout, cache, upload-artifact), not a named secret. The
`pact-broker` environment has a main-only branch policy, so no PR job may use it.

### Spec-to-example map

| Spec file | Requirement slug | Scenario slug |
|---|---|---|
| `spec/security/advisory_scan_spec.rb` | ci-fails-on-a-known-advisory | advisory-in-the-lockfile-fails-and-is-named |
| `spec/workflows/security_ci_spec.rb` | ci-fails-on-a-known-advisory | security-test-job-audits-the-committed-lockfile-with-no-bypass |
| `spec/workflows/security_ci_spec.rb` | the-release-dispatch-follows-a-passing-security-test | only-the-release-job-sends-the-dispatch-and-it-needs-security-test |
| `spec/bin/check_action_pins_spec.rb` | every-action-is-pinned-to-a-commit-sha | tag-only-action-fails-the-pin-check |
| `spec/bin/check_action_pins_spec.rb` | same | sha-without-an-exact-tag-comment-fails-the-pin-check |
| `spec/bin/check_action_pins_spec.rb` | same | acceptance-reusable-workflows-stay-on-a-suite-tag |
| `spec/bin/check_action_pins_spec.rb` | same | major-only-action-accepts-a-major-tag-comment |
| `spec/workflows/security_ci_spec.rb` | same | workflows-in-this-repo-pin-every-action |
| `spec/workflows/security_ci_spec.rb` | same | lint-job-installs-and-runs-pinact |
| `spec/workflows/dependabot_config_spec.rb` | dependabot-opens-update-prs-for-bundler-and-github-actions | both-ecosystems-update-weekly |
| `spec/workflows/dependabot_config_spec.rb` | same | minor-and-patch-updates-are-grouped-and-labelled |
| `spec/workflows/dependabot_config_spec.rb` | same | dependabot-leaves-the-acceptance-suite-to-the-owner |

Twelve scenarios in four requirements, one tagged example each (`requirement:` and
`scenario:` metadata with these slugs, as in the existing workflow specs). Existing
examples in `ci_workflow_spec.rb` or `cd_workflow_spec.rb` may already touch the
`release` job; overlap is accepted (different requirement, one tagged example each).
Fixtures: `spec/fixtures/action_pins/{tag_only,short_sha,sha_without_comment,acceptance_refs}.yml`
(from greeter-cli, unchanged), a new `spec/fixtures/action_pins/major_only.yml` (one
`aws-actions/setup-sam@<40 hex> # v2` line and one `actions/checkout@<40 hex> # v5`
line, with made-up SHAs), and `spec/fixtures/advisory/{Gemfile.lock,db/gems/rack/CVE-2019-16782.yml}` (from
greeter-cli, unchanged; rack 2.0.7 is outside both patched ranges). The advisory spec
runs the real `bundle exec bundle-audit check` with `--database` and no `--update`.
No example uses the network. The workflow specs honour `CI_WORKFLOW`, `CD_WORKFLOW`
and `SECURITY_SCAN` (a path to another `bin/security-scan`) so they can be run
against a mutated copy.

Expected red run, 12 new examples: 9 red (the four pin-check examples, the three
Dependabot examples, "Workflows in this repo pin every action" and the pinact lint
example) and 3 green on arrival, as guards of current behaviour (the advisory
example, the Security Test job example and the release-dispatch example). The
three get a mutated-copy proof, run once and not committed:
- Security Test: copies of `ci.yml` with `--ignore` added to a `run:`, with
  `continue-on-error: true` on a step, with `if:` on the job, and with `${{` in a
  `run:`; a copy of `bin/security-scan` with `--ignore`.
- Release dispatch: a copy of `ci.yml` with `security` removed from `release`'s
  `needs`; a copy where a second job sends the dispatch; a copy of `cd.yml` with a
  second trigger.
- Advisory: `ADVISORY_FIXTURE` pointing at a copy whose lockfile pins a fixed rack
  version.

## Security review

Run with `.kiro/steering/security-review.md`. The OWASP API Top 10, input reflection,
error leakage, log injection and IAM scope items are about the request handler,
which this change does not touch (`lib/` unchanged, no endpoint added); they do not
apply. Dependency confusion on greeter-core is S10. No new tooling sends traffic to a
deployed stage, so `X-Greeter-Synthetic` does not apply. No telemetry is added.

| # | Finding | Severity | Resolution |
|---|---|---|---|
| S1 | Unpinned actions run with credentials: `aws-actions/configure-aws-credentials@v4` (AWS deploy role, dev and prod), `softprops/action-gh-release@v2` (`contents: write`), `actions/create-github-app-token@v3` (App key; `ci.yml` notify-docs, `cd.yml` announce twice), `peter-evans/create-pull-request@v7` (`contents` and `pull-requests: write`). A moved tag runs new code with those. | High | Pin every action by SHA with the exact tag (owner runs pinact); `lint` fails on tag-only; Dependabot keeps pins current. |
| S2 | `cd.yml` trusts the `deploy-release` dispatch. Anyone who can send it can deploy a tag that CI failed, if a release asset exists (a hand-made release, or one from an earlier run). | Medium, accepted | Only repository writers can send `repository_dispatch`, and today the owner is the only writer. The spec records the gate that exists (job order in `ci.yml`). Follow-up F2. |
| S3 | `pinact -e '^greeterhq/greeter-acceptance/'` lets any ref through, including `@main`. The gate gets the candidate artifact. | Medium | `bin/check-action-pins` accepts that prefix only at `vX.Y.Z`, run in RSpec on the real workflows; `bin/check-acceptance-ref` still ties `gate.yml@` to `acceptance_ref`. Residual: a moved tag, covered by the `suite-tags` ruleset (owner-stated, not verified here). |
| S4 | The `CI` run is still in progress when the dispatch arrives, so `cd.yml` cannot read the run's conclusion, and nothing in `cd.yml` reads any CI result. | Medium, accepted | Same rationale as S2. A later check must read job conclusions (`Security Test` and the jobs `release` needs), not the run's. Follow-up F2. |
| S5 | `.bundler-audit.yml` can silence advisories with no flag. | Low | The no-bypass scenario asserts it is not tracked. |
| S6 | Dependabot could bump `gate.yml@` and leave `acceptance_ref`. | Low | `ignore` `greeterhq/greeter-acceptance*` on `github-actions`, asserted by a scenario; the owner re-pins by hand. |
| S7 | Dependency confusion on greeter-core: `Gemfile` has one source, `https://rubygems.org`, and `gem 'greeter-core', '~> 0.1'`; the lockfile pins it. | Low | No new source or gem. Dependabot (bundler) now also proposes greeter-core updates, besides `bump-core`; two PRs for one bump are possible and harmless. |
| S8 | `go install ...pinact@v5.0.2` fetches a tag and `go-version: stable` floats. | Low, accepted | The `lint` job has `contents: read` and no secrets; pinact runs with `--no-api` (no token); the module checksum database fixes content after first sight. |
| S9 | `pipx install cfn-lint checkov` in `Security Test` is unpinned. | Low, accepted | Out of scope (job kept as is). The job has `contents: read` and no secrets. |
| S10 | `bin/security-scan` runs `bundle-audit update \|\| printf WARN`: if the advisory database cannot be refreshed, the scan continues on the existing database. On a fresh runner there is none, so `check` fails; on a cached one it can pass on stale data. | Low, accepted | `bin/security-scan` is not changed. Follow-up F1. |
| S11 | Dependabot PRs get no repository secrets, so `contract` cannot read `PACT_BROKER_READ_TOKEN`. | Medium (operational) | The owner adds it as a Dependabot secret; owner check after merge. See the PR job table above: it is the only secret a PR job reads. |
| S12 | The dispatch uses `secrets.CD_DISPATCH_TOKEN \|\| secrets.GITHUB_TOKEN`, a PAT-style token; `.kiro/steering/security.md` prefers a GitHub App. | Low, existing | Not changed here (out of scope). |
| S13 | No new token, secret or permission. The pact-cli and ZAP image digests are not covered by Dependabot (no docker ecosystem). | None / Low | No change. |

No secret is written to the repo, logs or artifacts.

## Follow-ups (Phase 9)
- F1. `bundle-audit update` failure only warns in `bin/security-scan` (S10). Make it fail, or fail on a stale database. Changes `bin/security-scan`, so it is not part of this change.
- F2. Verify CI conclusions in `cd.yml` before any deploy (S2, S4): find the `CI` run for the tag's commit and require `success` for `Security Test` and the jobs `release` needs. It must read job conclusions, because the dispatch is sent while the run is in progress. It needs `actions: read`.

## Risks / trade-offs
- Until the owner runs pinact, the pin example and the CI `lint` step are red by design.
- The Ruby pin script overlaps pinact on purpose, so the rule is tested offline.
- A fixture advisory can drift from the live database; it proves only that
  bundler-audit fails and names things.
- The release gate in the spec is a statement about job order. It does not stop a
  dispatch sent by another writer (S2).

## Assumptions
- Capability path `dependency-scanning` (flat); job key `security` and name `Security Test` stay.
- `actions/setup-go@v6` as written by the owner; the agent writes it by tag.

## Open questions
None blocking. The owner checks after merge: Dependabot lists both ecosystems, the
first Dependabot PR's `contract` job gets its token and `vars.PACT_BROKER_BASE_URL`.
