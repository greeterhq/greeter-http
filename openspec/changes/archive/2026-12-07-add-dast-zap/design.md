# Design

## Context

See proposal.md for motivation and specs/ for requirements. Facts that shape the approach:

- `cd.yml` runs `resolve`, `can-i-deploy-stage`, `deploy-dev`, `gate`, `k6`, then the prod jobs. `restore-dev` runs when `gate` or `k6` fails. The `k6` job is the model for `zap`: `contents: read`, no AWS credentials, `persist-credentials: false`, the dev URL passed through `env:` from `needs.deploy-dev.outputs.api_url`.
- `openapi.yaml` has no `servers` key and one path, `POST /greetings`.
- `zaproxy/action-api-scan` at commit 5158fe4d9d8f (v0.10.0) runs `docker run -v $GITHUB_WORKSPACE:/zap/wrk/:rw --network=host -e ZAP_AUTH_HEADER -e ZAP_AUTH_HEADER_VALUE -e ZAP_AUTH_HEADER_SITE <docker_name> zap-api-scan.py -t <target> -f <format> -J report_json.json ...`. So a relative `target` resolves under `/zap/wrk`, the reports land in the workspace, and the action uploads them as the artifact `zap-dev` (checked in the action's `dist/index.js` at that commit). The action fails its own step only on ZAP exit code 3 (it could not scan the target), before uploading anything.
- `infra/template.yaml` is one template for dev and prod. It has `HttpLatencyP95Alarm` (AWS/ApiGateway `Latency`, p95, 60 s period, 5 periods, threshold 300 ms) and `Http5xxAlarm`, both keyed on the API id only, both notifying `PagingTopic`. The availability burn-rate alarms read the service's own metrics with `Synthetic=false`.
- The scripts in `bin/` are single-file Ruby with `#!/usr/bin/env ruby`; `bin/cold-start-gate` is the pattern for exit codes and `ERROR:` messages.

## Goals / Non-Goals

**Goals:**
- A release with an unaccepted Medium or higher finding stops before prod, and dev is restored.
- Every exception is visible in one reviewed file and expires.
- A broken scan, report or accepted-risks file never reads as "clean" and never reads as "blocked".

**Non-Goals:**
- Tuning ZAP's scan policy or request rate. The first real runs show whether that is needed.
- Moving any pipeline job other than the ones listed in the proposal.

## Decisions

### D1. Job placement and wiring
`zap` needs `[resolve, deploy-dev, gate, k6]`. The four promotion jobs add `zap` to their `needs`. `restore-dev` adds `zap` and its condition becomes:

```
always() && needs.deploy-dev.result == 'success' && (needs.gate.result == 'failure' || needs.k6.result == 'failure' || needs.zap.result == 'failure')
```

If `gate` or `k6` fails, `zap` is skipped and the existing clauses fire `restore-dev`. If `zap` itself fails (a block, a scan error or a gate error), the new clause fires it. A cancelled `zap` restores nothing, as with the other two. The comment block at the top of `cd.yml` and the failure message in `restore-dev` ("failed the acceptance gate or the SLO load test") are updated to name the scan.

Alternative: run ZAP in parallel with k6 to save time. Rejected: ZAP's traffic would sit inside k6's measured p95 window.

### D2. Steps of the `zap` job
1. `actions/checkout` (pinned by commit, S5) with `persist-credentials: false` and no `ref`: main's tip, as `k6` does. It supplies `bin/zap-target`, `bin/zap-gate`, `.zap/accepted-risks.yaml` and `.github/workflows/smoke-prod.yml` (D10).
2. A second `actions/checkout` (pinned by commit, S5) with `ref: ${{ needs.resolve.outputs.sha }}`, `path: release`, `sparse-checkout: openapi.yaml`, `sparse-checkout-cone-mode: false` and `persist-credentials: false`. It supplies `release/openapi.yaml`, the API description of the release being deployed (D10).
3. `ruby/setup-ruby` (pinned by commit, S5) with the repo's `RUBY_VERSION`, no `bundler-cache`. The bundle is not installed, so both scripts and the PROD_URL one-liner use only the Ruby standard library (`json`, `yaml`, `date`, `uri`); no gem may be required, and `bundle exec` is not used in this job. The other jobs in `cd.yml` use tags for these two actions; only this new job is pinned (S5).
4. One `run` step with `set -euo pipefail` that reads PROD_URL (D3) into a shell variable and runs `bin/zap-target "$DEV_URL" "$PROD_URL" release/openapi.yaml tmp/openapi.dev.yaml`, with `DEV_URL` set in `env:` to `${{ needs.deploy-dev.outputs.api_url }}`. A refusal fails the job before any scan step runs. The step writes nothing to `$GITHUB_OUTPUT` or `$GITHUB_ENV` (S7).
5. A `run` step that copies `bin/zap-gate` and `.zap/accepted-risks.yaml` to `$RUNNER_TEMP/zap-gate/` (S2).
6. `zaproxy/action-api-scan@5158fe4d9d8fcc75ea204db81317cce7f9e5453d # v0.10.0` with `target: tmp/openapi.dev.yaml`, `format: openapi`, `fail_action: false`, `allow_issue_writing: false`, `artifact_name: zap-dev`, `docker_name: ghcr.io/zaproxy/zaproxy@sha256:d0fa70b1d435b883ed66ab97f8b50a5406dc75e9fbaeef80a8884293c8f9437c`, and in the step's `env:` `ZAP_AUTH_HEADER: X-Greeter-Synthetic` and `ZAP_AUTH_HEADER_VALUE: 'true'`. No `rules_file_name`.
7. `"$RUNNER_TEMP/zap-gate/zap-gate" report_json.json "$RUNNER_TEMP/zap-gate/accepted-risks.yaml"`, with no `if:`. The gate and the exceptions come from the copies made before the scan, not from the workspace the ZAP container could write to (S2).

The job sets `permissions: {contents: read}` and `timeout-minutes` (see D8). The action's `token` input defaults to `github.token`; with issue writing off it is not used for any API call.

The image digest is the multi-arch index digest of the `stable` tag, resolved with `docker buildx imagetools inspect ghcr.io/zaproxy/zaproxy:stable` (linux/amd64 manifest `sha256:5ca82326...`, linux/arm64 `sha256:83c3f2f5...`). The runner pulls the amd64 manifest through the index. To upgrade, resolve the new tag's index digest the same way and replace it.

### D3. How PROD_URL is read, with no second copy
`.github/workflows/smoke-prod.yml` already commits `env.GREETER_BASE_URL`. The zap job reads it from the checked-out file:

```
ruby -ryaml -e 'puts YAML.safe_load_file(".github/workflows/smoke-prod.yml").fetch("env").fetch("GREETER_BASE_URL")'
```

and assigns it to a shell variable in the same `run` step that calls `bin/zap-target`, which receives it as a quoted argument. It is not written to `$GITHUB_OUTPUT` or `$GITHUB_ENV`, so a value with a newline cannot add outputs (S7). `fetch` raises if the key moves, which fails the job, so a rename of that key cannot silently disable the prod-host check. The URL is data from a committed file, not from an event, so it is not an injection source. Alternatives: a `vars.PROD_URL` repository variable (a second copy that can drift) or a literal in `cd.yml` (same).

### D4. `bin/zap-target`
Arguments `DEV_URL PROD_URL SOURCE OUT`. It parses both URLs with `URI`, refuses (exit 1, message on stderr, nothing written) when DEV_URL does not match `https://` followed by a host, or when the normalised hosts are equal (lower case, one trailing dot removed; S8), or when DEV_URL carries credentials (`user:pass@`). It then loads SOURCE with `YAML.safe_load_file` and refuses (exit 1, nothing written) when SOURCE has a `servers` key below the top level (path item or operation) or any `$ref` or other string value that is an `http://` or `https://` URL, since ZAP's importer would otherwise scan or fetch that location (S1). Only then it sets `servers` to `[{'url' => DEV_URL}]` and writes OUT in one step after every check passed (create `tmp/` if absent). Port and path are not compared: the rule is the host. Comments in `openapi.yaml` are lost in the copy; the copy is a scan input only.

Exit codes follow D7: 1 for a refusal, 3 for wrong arguments or an unreadable SOURCE. This is an assumption; the brief fixes only the refusal.

### D5. `bin/zap-gate`
Arguments `REPORT ACCEPTED [TODAY]`. Steps, in this order, so a bad accepted-risks file is an error even when the report is clean:

1. Parse TODAY (`YYYY-MM-DD`, default `Time.now.utc.to_date`); an invalid TODAY is exit 3.
2. Load and validate ACCEPTED with `YAML.safe_load_file(..., permitted_classes: [Date])` (aliases stay off; an unquoted `2027-01-01` loads as a `Date`, which plain safe loading would reject): it must be a YAML list. Each entry needs non-empty `pluginid`, `owner`, `reason` and an `expires` that is a real `YYYY-MM-DD` date no more than 90 days after TODAY (`expires - TODAY <= 90`); a later date is exit 3 with the reason on stderr, checked for every entry whether or not its alert appears in the report, so an exception cannot outlive 90 days without a new review. An entry that has already expired is still valid, only ineffective. `pluginid` is compared as a string, since YAML reads `10038` as an integer.
3. Load REPORT with `JSON.parse` (never `JSON.load`): a `site` array of objects with `alerts` arrays. A document without `site`, or with an empty `site` array, is exit 3, never "clean": a report that names no scanned site is evidence that nothing was scanned (S3). A scan of a site with no alerts has a `site` entry with an empty `alerts` array; the first real run confirms ZAP writes that (Follow-up).
4. Count alerts by `riskcode` (a string in ZAP's JSON): 3 High, 2 Medium, 1 Low, 0 Informational. Any other `riskcode` is exit 3 (S3). An alert is blocking when `riskcode >= 2` and no accepted entry has the same `pluginid` and `expires > TODAY`. `expires == TODAY` is expired.
5. Print the four counts, then for each blocking alert its `pluginid`, name and instance count (the alert's `count`, else the length of `instances`). Only those three fields are read from an alert for output, so request and response data in `instances` is never printed. Every printed line starts with fixed text, never with report data. Names are stripped of control characters and cut to 120 characters, and a `pluginid` that is not made of letters, digits, `.`, `_` or `-` prints as `?` (it still never matches an accepted risk), so report data cannot start a workflow command in the log (S6).

Exit 0 when nothing blocks, 1 when something blocks, 3 for every error. The main body is wrapped in a rescue that maps any unexpected exception to 3 (see D7).

An empty accepted-risks file (no list) is exit 3, not an empty list: the shipped file is `[]` with a comment, so an emptied file is a mistake worth a red run.

### D6. `.zap/accepted-risks.yaml`
The shipped file is a comment block followed by a line containing `[]`, so the starting file is a valid empty list and not an empty file (which `bin/zap-gate` rejects, D5). The comment describes `pluginid` (ZAP plugin id from the report), `owner` (who answers for the exception), `reason` (why it is acceptable) and `expires` (`YYYY-MM-DD`; the day it expires is already blocked, and the date may be at most 90 days after the day the gate runs, so a longer exception makes the gate fail with exit 3 and must be renewed in pieces). The comment in the file states this limit. Why 90 days: an exception is a decision about a finding at one point in time; a quarter is long enough to schedule a fix and short enough that the decision is made again. One entry accepts every alert with that plugin id, on every path. A narrower match (by URL or parameter) is not offered; add it only when a real exception needs it.

### D7. Why exit 1 is reserved for blocked
`bin/zap-gate` has three outcomes that a person or a later tool must tell apart: clean (0), findings that need triage or an accepted risk (1), and "the check itself did not work" (3). The workflow treats any non-zero code as a red job, so this is not about the pipeline's own behaviour. It is about what the code means to the reader of a log, and what a script that wraps the gate may safely do. If a crashed gate also exited 1, "blocked" would be indistinguishable from "broken", and the usual response to a block (accept the risk, with an expiry) would be applied to a tool failure. The rule matches `bin/cold-start-gate`.

Ruby makes this easy to get wrong: an uncaught exception exits 1. The scripts therefore rescue `StandardError` (and `SystemExit` is left alone) at the top level and exit 3 with `ERROR: ...` on stderr. The malformed-report and missing-report examples exercise this path.

### D8. Expected scan duration
Estimate, not a measurement: 10 to 25 minutes of scanning plus 1 to 2 minutes to pull the image, for one operation (`POST /greetings`) with three inputs (body, `Idempotency-Key`, `X-Greeter-Synthetic`). ZAP's active scan sends many requests per input and per rule. The stage's route throttle is 25 requests per second with a burst of 50, and ZAP's default of a few threads per host usually stays below that. Responses of 429 would reduce coverage without failing the scan, so the first runs should check the report for them.

The job sets `timeout-minutes: 40` so a stuck scan cannot hold the `cd-deploy` concurrency group indefinitely (concurrency is serialised and never cancelled). A timeout fails the job and restores dev. The value is accepted; the first runs show whether the scan fits.

### D9. What ZAP's traffic does to the dev latency alarm
`HttpLatencyP95Alarm` reads `AWS/ApiGateway` `Latency` for the API id. API Gateway cannot tell synthetic requests from real ones, so every ZAP request counts in that p95, as `docs/slos.yaml` already states for the latency SLO. `Http5xxAlarm` has the same blind spot. The availability burn-rate alarms are not affected: they read `Synthetic=false`, and ZAP sends the synthetic header on every request.

Effect: the p95 alarm needs five consecutive 60-second periods above 300 ms to fire. Most ZAP requests are rejected input (400, 413, 422) that the app answers faster than a valid write, so a sustained breach is unlikely but possible, for example with cold starts when a fuzzing burst raises concurrency. A page on the dev alarm would be a real observation (slow answers to hostile input), and nothing a user depends on is on dev.

Acceptable: yes. k6 already sends 60 seconds at 10 requests per second to the same alarm, the scan runs once per release, and the alarm is on the dev stack, not prod. The proposal changes neither the alarm nor the SLO. If the dev alarm pages during a scan more than occasionally, the follow-up is to slow the scan (ZAP request-rate options through `cmd_options`) rather than to exclude synthetic traffic from the alarm, which API Gateway cannot do. Scan-induced dev alarms are accepted whether or not anyone is subscribed.

`cd.yml` passes no parameter overrides to `sam deploy`, so whether dev's `PagingTopic` has an email subscriber depends on the stack's current `AlarmEmail` value. Result of that check: dev's `AlarmEmail` is empty, so the `HasAlarmEmail` condition is false, no email subscription exists, and nobody is emailed when a scan trips a dev alarm. The alarm still changes state in CloudWatch.

### D10. Tools and exceptions from main, API description from the release
The job uses two checkouts. The default-ref checkout (main's tip, as `k6` does) supplies `bin/zap-target`, `bin/zap-gate` and `.zap/accepted-risks.yaml`. The release checkout (`ref: needs.resolve.outputs.sha`, `path: release`, sparse to `openapi.yaml`, non-cone mode, no persisted credentials) supplies `release/openapi.yaml`, which is passed to `bin/zap-target` as SOURCE.

Why: the current tools and the current exceptions always apply, so redeploying an old tag cannot bring back an exception that has since expired or been removed, and a tag from before this change still has a gate to run. The scan still targets the API description of the release being deployed, so a route added or changed in the release is scanned. `path: release` keeps the sparse checkout from overwriting the main checkout's `openapi.yaml`, and with `sparse-checkout-cone-mode: false` the pattern `openapi.yaml` is a gitignore-style pattern that selects that file.

Alternatives: check out only the release commit (an old tag would have no scripts, and its accepted-risks file would be the one from that time); check out only main (the scan could describe an API that is not the one deployed to dev).

### D11. The report artifact
The `zap-dev` artifact holds the JSON, Markdown and HTML reports. They can contain request and response excerpts from dev (evidence fields). The gate never prints them, but the artifact is downloadable by anyone with read access to the repository's runs, and the default retention applies. Dev holds only synthetic data, so this is accepted.

## Security considerations

Reviewed against `.kiro/steering/security-review.md` (the checklist and its Wave 1 additions). "Code" means the finding needs a script or workflow change and has a task in tasks.md.

| # | Finding | Checklist item | Severity | Code | Resolution |
|---|---------|----------------|----------|------|------------|
| S1 | `bin/zap-target` replaces only the top-level `servers`. A `servers` key on a path item or operation, or a remote `$ref` / URL in SOURCE, would make ZAP's importer scan or fetch another location, including prod or a runner-local address, without passing the prod-host check. | ZAP must never target prod | Medium | Yes | `bin/zap-target` refuses SOURCE with a nested `servers` key or any http(s) URL value (D4). Task 2.1. |
| S2 | The action makes `$GITHUB_WORKSPACE` world-writable and mounts it read-write into the ZAP container. The container could change `bin/zap-gate` or `.zap/accepted-risks.yaml` before the gate step runs them, and so turn the gate into a pass. The image is digest-pinned, so this needs a compromised image or add-on, but the gate is the control this change exists for. | Third-party code in CD | Medium | Yes | Copy the gate and the exceptions to `$RUNNER_TEMP` before the scan and run those copies (D2 steps 5 and 7). The report, which the container writes, is parsed as untrusted data (D5). Tasks 3.1, 1.4. |
| S3 | A scan that exercised nothing (import found no operations, wrong target) can yield a report with no `site`, which the earlier gate design treated as clean. An unexpected `riskcode` value was also not handled. | Fail-closed gating | Medium | Yes | Empty `site` and any `riskcode` outside 0 to 3 are exit 3 (D5). Task 2.2. Depends on ZAP writing a `site` entry for a scanned site with no alerts; the first run confirms it. |
| S4 | The OpenAPI file declares the `X-Greeter-Synthetic` header as a parameter, so ZAP may fuzz it. ZAP's auth-header replacer rule applies to every request ZAP sends and sets that header to `true`, so fuzzed values should be overwritten. If any request escaped, it would count as real traffic on dev, in the `Synthetic=false` SLI and in the real guest counts. | Traffic to a stage must send `X-Greeter-Synthetic: true` | Low | No | Verify on the first run: `Requests` with `Synthetic=false` on the dev stack is zero in the scan window (Follow-up in tasks.md). |
| S5 | The new job would use `actions/checkout@v5` twice and `ruby/setup-ruby@v1`. The checklist requires full commit SHAs with the tag in a comment. The existing jobs use tags; only the new job is in scope. | Third-party actions pinned by SHA | Low | Yes | Pin the three steps of the `zap` job by commit (D2). Task 3.1. |
| S6 | The gate prints the alert name and `pluginid` from a file the container wrote. A value with a newline and `::error::` could inject a workflow command into the log. | Log injection | Low | Yes | Fixed line prefixes, control characters stripped, names cut to 120, odd `pluginid` printed as `?` (D5). Task 2.2. |
| S7 | PROD_URL was to travel through `$GITHUB_OUTPUT`; a value with a newline would add outputs. The value comes from a committed file on main, not from an event, so exposure is low. | Payloads are data, passed through env | Low | Yes | Read and use it inside one `run` step; no `$GITHUB_OUTPUT` or `$GITHUB_ENV` writes (D2 step 4, D3). Task 3.1. |
| S8 | The prod-host comparison was a lower-case string match. `host.example.com.` (trailing dot) names the same host. DEV_URL with `user:pass@` is also never wanted. | ZAP must never target prod | Low | Yes | Normalise the host (lower case, one trailing dot removed) and refuse credentials in DEV_URL (D4). Task 2.1. |
| S9 | The `zap-dev` artifact holds alert evidence (request and response excerpts from dev) for the default retention. | Error leakage, input reflection | Info | No | Accepted (D11). Dev holds only synthetic data. |
| S10 | The action's default `token` input is `github.token`, handed to a third-party action. | Least-privilege tokens | Info | No | Accepted. The job holds `contents: read` only, checkouts keep no credentials, and issue writing is off, so the token is not used for any API call. |
| S11 | ZAP may install or update add-ons when it starts, which the image digest does not pin. | Third-party code in CD | Info | No | Check the first run's ZAP log for add-on downloads (Follow-up). Not asserted here. |
| S12 | ZAP can create many synthetic counter and idempotency items in dev's DynamoDB. | OWASP API4 (resource consumption) | Info | No | Accepted. The route throttle (25 requests per second, burst 50) bounds the rate, idempotency records expire after `IdempotencyTtlSeconds` (default 24 h), and the data is the synthetic key space on dev. |

Checked and not affected:
- IAM scope: the `zap` job has no AWS credentials, no `id-token` permission and no `environment`.
- Secrets: no new secret or token; `ZAP_AUTH_HEADER` values are not secret.
- Dependency confusion on greeter-core: both scripts use the Ruby standard library only, and no gem is installed in the job.
- Telemetry and guest names: the gate prints no guest data. The dev service already logs a `name_hash`, not names, for ZAP's requests.
- Handler behaviour (OWASP API Top 10, input reflection, error leakage in responses): the change does not touch the handler. Findings from ZAP about it arrive through the gate.

## Risks / Trade-offs

- [ZAP finds a Medium that is a false positive and blocks every release] → record it in `.zap/accepted-risks.yaml` with an owner, a reason and an expiry; the exception is a reviewed pull request.
- [A real accepted risk silently outlives its reason] → expiry is mandatory and a risk expires on its date, so the gate blocks again until someone renews it.
- [The `stable` tag moves and the pinned image goes stale] → the digest is pinned on purpose; upgrading is a pull request that replaces the digest.
- [The action's shell command interpolates `target`] → the target is the fixed path `tmp/openapi.dev.yaml`, not user input.
- [Scan finds nothing because ZAP could not reach dev] → ZAP exits 3 and the action fails the step; the gate step is skipped and the job is red.
- [The gate runs on an empty or partial report] → a report without `site` is exit 3, never clean.
- [Dev latency alarm pages during a scan] → see D9.
- [Gate and wiring tests cannot prove the scan ran against real ZAP] → the first real release exercises it, as with k6. The tests prove the wiring, the pins and the gate's decisions.

## Migration Plan

1. Land the change on `main`. The first release after it runs the scan. `.zap/accepted-risks.yaml` is empty, so any Medium or higher finding on the first run blocks the release.
2. If the first run blocks on a finding, fix it or accept it with an owner and an expiry, and cut a new release.
3. Rollback: revert the commit. `zap` disappears and the pipeline is as before.

## Verification

Commit 748ec3e, merged in PR #50 as bce9acf, released as v0.5.28.

**Local proof (2026-12-07).** ZAP imported 2 URLs and probed 26. It reported 117 PASS, 0 FAIL and 3 WARN, and exited 2. `bin/zap-gate` printed High 0, Medium 0, Low 3, Informational 2 and PASS (exit 0). The report had one `site` entry, for the dev host, and the empty-`site` rule did not misfire. That scan had alerts (3 Low, 2 Informational), so S3's assumption that ZAP also writes a `site` entry for a scanned site with no alerts at all is not observed; if a release scans with zero alerts and the gate exits 3 on "no scanned site", relax the rule then.

**Release.** CD run https://github.com/greeterhq/greeter-http/actions/runs/47781998637 (v0.5.28). Every job succeeded except `Restore dev` and `Record deployment (restored stage)`, which were skipped, as expected when nothing failed. The `ZAP API scan (dev)` job took 1 min 31 s, far below the 10 to 25 minute estimate in D8, and uploaded `zap-dev` with `report_json.json`, `report_md.md` and `report_html.html`. The gate printed PASS.

**Findings.** Three Low findings, all on `POST /greetings` (201):

| pluginid | Finding |
|---|---|
| 10021 | X-Content-Type-Options Header Missing |
| 10035 | Strict-Transport-Security Header Not Set |
| 90004 | Cross-Origin-Resource-Policy Header Missing or Invalid |

They are below the Medium threshold, so they are not accepted risks and `.zap/accepted-risks.yaml` stays empty. They are recorded as a follow-up: set these response headers.

**`bin/zap-target` and `tmp/`.** It creates only the last missing folder of OUT, one level. That is enough for `tmp/openapi.dev.yaml` in CI.

**Post-release check (v0.5.28, scan window 2026-12-07 08:41 to 08:43 UTC).** Observed with exact CloudWatch metric queries on the dimension set `[Service, Stack, Synthetic]`, summed over one 120-second period, and on the full job log and the `zap-dev` report:
- **Synthetic split:** `Requests` with `Synthetic=true` was 131. `Requests` with `Synthetic=false` returned an empty value list (`syn_false` empty), and listing the `Synthetic=false` series that exist for dev returned `[]`, so that series has never been emitted on dev. Result: zero `Synthetic=false` requests on the dev stack during the scan window. S4 holds: ZAP's header replacer marked every request as synthetic, including those from fuzzing the declared `X-Greeter-Synthetic` parameter.
- **Add-ons:** no add-on lines in the full job log (464 lines checked, 0 lines mention add-ons); ZAP's internal `zap.log` is not captured. S11 is therefore not observed in the job log, and not ruled out inside the container.
- **Site entries:** the `zap-dev` report has one site entry, `https://q2ypn34esg.execute-api.eu-west-2.amazonaws.com`, with 5 alerts (the 3 Low and 2 Informational the gate counted). It is the dev host and differs from the prod host committed in `smoke-prod.yml` (`dhsuw1brrc`), so ZAP did not touch prod.
- **The `b8a594e` commit:** the value `b8a594ea514ff44cadb5342986c68b1eac6e22ed` appears once, on line 5 of the job log, labelled `Commit:`. It is not the v0.5.28 tag object (`36b0e40dcc61172744a57f10f9e5fb430d4904db`) and not the commit that tag points to (`bce9acf1d03570416b90611f70edc12979441459`, which is also the run's `head_sha`). The GitHub API reports no such commit in greeterhq/greeter-http, and the owner's `git cat-file` could not find it. It is not a greeter-http object, so it is not recorded as a release commit; the log gives no further context.

