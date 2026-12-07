# Tasks

Tests carry `requirement:` and `scenario:` metadata with the slugs of the spec headings, as in `spec/workflows/cd_k6_spec.rb`. Never edit a test to make it pass; if one looks wrong, stop and say so.

- Tasks 1.x are done only while the owner has the test guard open. Tasks 2.x to 4.x are done only while it is closed.
- Never edit an existing spec file. New spec files and fixtures are the only files added under `spec/`.
- Never commit. The owner makes every commit.

## 1. Red tests

- [x] 1.1 Add fixtures under `spec/fixtures/zap/`: reports `clean.json`, `low-only.json`, `medium.json`, `high.json`, `malformed.json`, `no-site.json` (empty `site`), `bad-riskcode.json`, `hostile-name.json` (a name with a newline and `::error::x`); `clean.json` has one site with no alerts; accepted files `empty.yaml`, `accepted-medium.yaml` (its `expires` is exactly 90 days after the TODAY the "90 days ahead" example passes), `accepted-too-far.yaml` (the same entry, with `expires` 91 days after that TODAY), `invalid-entry.yaml`; a small `openapi.source.yaml`, plus `openapi.nested-servers.yaml` and `openapi.remote-ref.yaml`. Verify `ls spec/fixtures/zap` lists them and no report holds a request or response body that the gate could print by accident (a unique marker string sits in `instances` for the no-bodies check).
- [x] 1.2 Write `spec/bin/zap_gate_spec.rb`: one example per scenario of "The gate blocks on unaccepted Medium or higher alerts" (clean, low-only, medium, high, accepted-medium, expired-accepted-medium with `expires` equal to TODAY), "An accepted risk expires within 90 days" (an expiry 90 days ahead is valid, an expiry more than 90 days ahead is an error) and "Exit code 1 means blocked and nothing else" (malformed report, missing report, no scanned site, unknown risk code, report text cannot start a workflow command, invalid accepted entry). Verify each fails with a missing-file or expectation error, not a syntax error.
- [x] 1.3 Write `spec/bin/zap_target_spec.rb`: dev URL written into `servers`, prod host refused, same host with different case or a trailing dot refused, non-https refused, dev URL with credentials refused, SOURCE with nested `servers` or a remote `$ref` refused, nothing written on refusal. Verify red for the right reason.
- [x] 1.4 Write `spec/workflows/cd_zap_spec.rb`, parsing `cd.yml`: `zap` needs `k6`; the four promotion jobs need `zap`; `restore-dev` needs `zap` and its `if` includes `needs.zap.result == 'failure'` and keeps its other conditions; the two checkouts (one with no `ref`; the second with `ref` equal to `needs.resolve.outputs.sha`, `path: release`, `sparse-checkout: openapi.yaml`, `sparse-checkout-cone-mode: false`, `persist-credentials: false`, and `release/openapi.yaml` passed to `bin/zap-target` as SOURCE); the pinned action commit and the commit pins of `actions/checkout` and `ruby/setup-ruby` in the job; the copy of `bin/zap-gate` and `.zap/accepted-risks.yaml` to `$RUNNER_TEMP` before the scan, and the gate step running the copies; no `$GITHUB_OUTPUT` or `$GITHUB_ENV` write in the job; the digest-pinned `docker_name`; both `ZAP_AUTH_HEADER` variables and no `ZAP_AUTH_HEADER_SITE`; the other scan inputs; permissions and checkout; the gate step; the `env:`-only dev URL; the PROD_URL read from `smoke-prod.yml`. One example per scenario of the requirements "A ZAP scan of dev gates promotion to prod", "ZAP never targets the prod stage", "Every ZAP request is marked as synthetic" and the new restore scenario in "A failed gate restores dev to the last recorded release". Verify red.
- [x] 1.5 Write `spec/bin/zap_accepted_risks_spec.rb` for "The accepted-risks file starts empty and is explained". Verify red.
- [x] 1.6 Run the new spec files and record that every new example is red for the right reason; the owner commits `test(add-dast-zap): red`.

## 2. Scripts

- [x] 2.1 Implement `bin/zap-target` (design D4), executable, `# frozen_string_literal: true`, rescue to exit 3, requiring only the Ruby standard library (`json`, `yaml`, `date`, `uri`; no gem, since the `zap` job installs no bundle). Include the S1 and S8 refusals from D4: nested `servers`, any http(s) URL value in SOURCE, credentials in DEV_URL, and host comparison after lower-casing and removing one trailing dot. Verify `grep -n "require" bin/zap-target` lists only those libraries, `spec/bin/zap_target_spec.rb` passes and `bundle exec rubocop bin/zap-target` is clean.
- [x] 2.2 Implement `bin/zap-gate` (design D5, D7), same conventions and the same standard-library-only rule. Include the S3 and S6 rules from D5: exit 3 for an empty `site` or a `riskcode` outside 0 to 3, `JSON.parse` only, fixed line prefixes, control characters stripped, names cut to 120, an odd `pluginid` printed as `?`, and `permitted_classes: [Date]` for the accepted-risks file. Add the 90-day rule from D5: an entry whose `expires` is more than 90 days after TODAY is exit 3 with the reason on stderr, checked for every entry even when the report has no alerts. Verify `grep -n "require" bin/zap-gate` lists only standard-library names, `spec/bin/zap_gate_spec.rb` passes and rubocop is clean.
- [x] 2.3 Add `.zap/accepted-risks.yaml` (the comment from D6, which names the four fields and states the 90-day limit, then a line containing `[]`, so the file is a valid empty list and not an empty file). Verify `ruby -ryaml -e 'p YAML.safe_load_file(".zap/accepted-risks.yaml")'` prints `[]`, and `spec/bin/zap_accepted_risks_spec.rb` passes.
- [x] 2.4 Check both scripts by hand against a ZAP-shaped report: `bin/zap-gate` on `spec/fixtures/zap/medium.json` exits 1 and prints no marker string. Verify with `echo $?` and `grep`.

## 3. Pipeline

- [x] 3.1 Add the `zap` job to `.github/workflows/cd.yml` (design D2, D8, D10: two checkouts, `timeout-minutes: 40`; S2, S5, S7: the gate and exceptions copied to `$RUNNER_TEMP` before the scan and run from there, `actions/checkout` and `ruby/setup-ruby` pinned by commit with the tag in a comment, one `run` step that reads PROD_URL and calls `bin/zap-target`, no `$GITHUB_OUTPUT` or `$GITHUB_ENV` write). Resolve each commit with `git ls-remote <repo> refs/tags/<tag>` (peeled `^{}` line for annotated tags) and add `zap` to the `needs` of `can-i-deploy-prod`, `deploy-prod`, `announce-stage` and `record-stage`. Verify the wiring examples for these pass.
- [x] 3.2 Extend `restore-dev`: add `zap` to `needs`, add the `needs.zap.result == 'failure'` clause to `if:`, and update its failure message and the header comment of `cd.yml`. Verify `spec/workflows/cd_zap_spec.rb` passes, `cd_k6_spec.rb` passes unchanged, and `cd_workflow_spec.rb` passes with only the two red-step edits to its restore-dev assertions.
- [x] 3.3 Verify the pinned values: `docker buildx imagetools inspect ghcr.io/zaproxy/zaproxy@sha256:d0fa70b1d435b883ed66ab97f8b50a5406dc75e9fbaeef80a8884293c8f9437c` succeeds, and `git ls-remote https://github.com/zaproxy/action-api-scan refs/tags/v0.10.0` resolves to the commit in the workflow (annotated tags: check the peeled `^{}` line).

## 4. Verify and docs

- [x] 4.1 Document how to read the report, add an accepted risk and renew it, in `docs/` (a short `docs/dast.md`, linked from `README.md`). Verify the documented `bin/zap-gate` command runs as written against a fixture.
- [x] 4.2 Run `bundle exec rspec`, `bundle exec cucumber`, `bundle exec rubocop`, `sam validate --lint -t infra/template.yaml` and `openspec validate add-dast-zap --strict --no-interactive`; all pass. `sam validate` needs the SAM CLI on the Mac; if `sam` is not found, report that and carry on with the rest. Verify `git status` shows no changes to existing files under `spec/` or `features/`.
- [x] 4.3 The owner commits `feat(add-dast-zap): ...`.

## Workflow follow-up

- Archive the change after review and after the first release has run the scan.
- Check the first real scan's duration, 429 count and dev alarm state against design D8 and D9.
- Checked on the first real scan, v0.5.28, 2026-12-07 (design S3, S4, S11; evidence in design.md "Verification"):
  - Site entries: the `zap-dev` report has one, `https://q2ypn34esg.execute-api.eu-west-2.amazonaws.com`, with 5 alerts. A report with no alerts at all was not observed.
  - `Requests` with `Synthetic=false` on the dev stack, 08:41 to 08:43 UTC: zero (the query returned no values, and no `Synthetic=false` series exists for dev). `Synthetic=true` was 131.
  - Add-ons: no add-on lines in the full job log (464 lines checked); ZAP's internal `zap.log` is not captured.
