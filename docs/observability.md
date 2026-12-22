# Observability & operations — greeter-http

How to see what the service is doing, the alarms that page, and how to roll back.

## Structured logs

Every request emits one JSON line to the Lambda log group
(`/aws/lambda/<function>`), plus an API Gateway access log line to
`/aws/apigateway/greeter-http-access`. The application log fields are:

| Field | Meaning |
| --- | --- |
| `service` | Always `greeter-http` (filter tag). |
| `outcome` | `created`, `replayed`, `invalid_name`, `malformed_request`, `missing_idempotency_key`, `payload_too_large`, `idempotency_key_reused`, `unavailable`, `internal_error`, `not_found`. |
| `status` | HTTP status code. |
| `duration_ms` | Server-side request duration. |
| `synthetic` | `true` for monitoring (canary) traffic; `false` for real users. |
| `correlation_id` | From the `x-amzn-trace-id` header (falls back to the API GW request id). |
| `name_hash` | `sha256:<hex>` of the guest name — never the name itself. |
| `greeter_core_version` | The composed `Greeter::Core::VERSION` that handled the request. |
| `error` | Present only on `unavailable` / `internal_error`; the cause class + message. |

> Real-user dashboards should filter `synthetic = false` so the canary's
> traffic (every 5 minutes) doesn't skew the numbers.

## CloudWatch Logs Insights queries

Run these against the Lambda log group. Adjust the time range in the console.

### Latency p50 / p95 / p99 (real traffic)

```
fields duration_ms
| filter service = "greeter-http" and synthetic = false
| stats
    pct(duration_ms, 50) as p50,
    pct(duration_ms, 95) as p95,
    pct(duration_ms, 99) as p99,
    count(*) as n
```

### Latency percentiles per 5-minute bin (trend)

```
fields duration_ms
| filter service = "greeter-http" and synthetic = false
| stats pct(duration_ms, 95) as p95 by bin(5m)
```

### Error rate by outcome

"Error" here means a server-side failure (`unavailable`, `internal_error`);
4xx client rejections are counted separately so a burst of bad requests doesn't
look like an outage.

```
fields outcome
| filter service = "greeter-http" and synthetic = false
| stats count(*) as n by outcome
| sort n desc
```

Error *ratio* in one number:

```
fields outcome
| filter service = "greeter-http" and synthetic = false
| stats
    sum(outcome in ["unavailable","internal_error"]) as errors,
    count(*) as total,
    (errors * 100.0 / total) as error_pct
```

### Error rate by greeter-core version (regression triage)

Use this right after a `greeter-core` bump to see whether errors or latency
moved with the version. If `0.1.3` shows a higher `error_pct` or `p95` than
`0.1.2`, suspect the bump.

```
fields outcome, duration_ms, greeter_core_version
| filter service = "greeter-http" and synthetic = false
| stats
    count(*) as total,
    sum(outcome in ["unavailable","internal_error"]) as errors,
    (errors * 100.0 / total) as error_pct,
    pct(duration_ms, 95) as p95
  by greeter_core_version
| sort greeter_core_version desc
```

### Trace one request end to end

```
fields @timestamp, outcome, status, duration_ms, greeter_core_version
| filter correlation_id = "PASTE-TRACE-ID-HERE"
| sort @timestamp asc
```

## Traces and metrics (OpenTelemetry and EMF)

Design and reasons: `docs/adr/0003-telemetry-port-and-backends.md`.

**Spans.** Each `POST /greetings` request has a span named `greeting.create`,
a child of the Lambda X-Ray trace (the parent comes from `_X_AMZN_TRACE_ID`, else
the `X-Amzn-Trace-Id` header). Spans go to X-Ray through the ADOT collector layer.

| Span attribute | Meaning |
| --- | --- |
| `outcome` | Same values as the log field `outcome`. |
| `greeter_core_version` | The composed `Greeter::Core::VERSION`. |
| `name_hash` | `sha256:<hex>` of the guest name, never the name. |
| `synthetic` | `true` for monitoring traffic. |
| `error.type` | Set with status ERROR on `unavailable` and `internal_error` (the outcome code). |

**Metrics.** Every request writes two CloudWatch EMF lines to stdout, in the
namespace `greeterHQ/greeter-http`. Dimension sets: `[Service, Stack, Synthetic]`
and `[Service, Stack, Synthetic, Outcome]`, with `Service` = `greeter-http`.

| Metric | Unit | Meaning |
| --- | --- | --- |
| `Requests` | Count | One per request. |
| `Duration` | Milliseconds | Server-side request duration. |

`Stack` is the stack name of the environment the function runs in
(`GREETER_STACK_NAME`, which the Terraform root sets to its `stack_name`,
`greeter-http-<environment>`), so stage and prod, which share an account and
region, write separate series. It is `unknown` when the variable is
unset or empty; a stack whose alarms see no data may be running without it.
Lines written before the `Stack` dimension existed have no such series, and the
SLO alarms cannot see them.

`Synthetic` is `true` or `false` (from `X-Greeter-Synthetic`). `Outcome` is
`created` (201), `replayed` (200), `client_error` (other 4xx) or `server_error`
(5xx).

If the collector is unreachable the request still succeeds. The adapter logs one
line per invocation with `error_class` and the message `telemetry export failed`,
nothing else.

## Paging alarms

Three CloudWatch alarms notify the **paging SNS topic** (`PagingTopicArn`
stack output). Subscribe a real destination via the `AlarmEmail` parameter or
by wiring the topic to PagerDuty/Slack.

| Alarm | Fires when | Why it matters |
| --- | --- | --- |
| **Http5xxAlarm** | API Gateway 5xx rate > 5% for 5 min | Users are getting server errors. |
| **HttpLatencyP95Alarm** | API Gateway p95 latency > 300 ms (the latency SLO in `docs/slos.yaml`) for 5 min | The service is slow for most users. |
| **CanarySuccessAlarm** | The health canary's `SuccessPercent` < 100% (one run), or no data | The end-to-end checks (greeting increments, 400 on malformed, p95 < 300 ms) are failing — or the canary itself stopped running. |

The canary runs `bin/smoke`'s checks every 5 minutes against the live endpoint,
tagged `x-greeter-synthetic: true` so its traffic is isolated (see below).

## SLOs

Two service level objectives, both defined in **`docs/slos.yaml`** (schema
`greeterhq.slos.v1`), the single source of truth:

| SLO | Objective | SLI |
| --- | --- | --- |
| `availability` | 99.9% over 28 days | `Requests` that are not `Outcome=server_error`, for non-synthetic traffic of one stack. A 4xx counts as available. |
| `latency_p95` | p95 under 300 ms over 28 days | API Gateway `Latency` p95. It covers all requests, synthetic and failed ones included, because API Gateway cannot tell them apart. |

The Terraform root `infra/terraform/greeter-http` reads `docs/slos.yaml` and
passes the error budget, burn rates, window periods and latency threshold to the
observability module, and a Terraform test of the root fails when a passed value
differs from the file or from the module default. k6 reads `perf/k6/slos.json`, generated
from the file by `bin/slo-export`; run it after editing `docs/slos.yaml`, or
a spec fails and names the command.

**Alarms** (per stack, each reading only its own `Stack` series). The error-ratio
thresholds are the burn rate times the error budget of 0.001.

| Alarm | Fires when | Notifies |
| --- | --- | --- |
| `FastBurnPageAlarm` | `FastBurn1hAlarm` and `FastBurn5mAlarm` are both in alarm (error ratio above 0.0144, a 14.4x burn) | `PagingTopic`, description starts with `PAGE` |
| `SlowBurnTicketAlarm` | `SlowBurn6hAlarm` and `SlowBurn30mAlarm` are both in alarm (above 0.006, a 6x burn) | `PagingTopic`, description starts with `TICKET` |

The four window alarms notify nobody. `PagingTopic` is the only topic, so a
ticket lands where pages do; filter on the `PAGE` and `TICKET` prefixes. A
window with no requests is not in alarm.

**Dashboard** `<stack>-slo` (for example `greeter-http-prod-slo`): availability
over 28 days, the error budget remaining, the 1h and 6h burn rates (lines at 14.4
and 6) and the p95 latency (line at 300 ms).

**Load gate.** After the acceptance gate, the CD job `k6` runs
`perf/k6/slo.js` against stage for 60 seconds at 10 requests per second (after a
warm-up that is not measured). It fails on a p95 of 300 ms or more or on any 5xx.
A failure blocks prod approval, announces nothing and restores stage, as a failed
gate does. The job holds no AWS credentials; it takes the stage URL from the
`deploy-stage` job. k6 measures from a GitHub runner, so its latency includes the
network and a breach can be noise.

**Weekly report.** `.github/workflows/slo-report.yml` runs `bin/slo-report`
every Monday and uploads `slo-report` (`tmp/slo-report.json`): per SLO the
objective, `sli`, `budget_remaining` (negative when overspent) and the 1h and 6h
burn rates. Run it by hand with the workflow's manual dispatch. The 28-day
figures fill in over four weeks after the `Stack` dimension appears. The role
and variables it needs are in `infra/terraform/shared/policies/README.md`.

**Limits.**

- The availability SLI is blind to failures that write no EMF line: a timeout, an
  out-of-memory kill, a crash during init, or a 5xx that API Gateway produces.
  In a total outage no `Requests` datapoint arrives and the burn-rate alarms
  stay OK. `Http5xxAlarm` (API Gateway 5xx) and `CanarySuccessAlarm` do see
  those failures and remain the backstop.
- A cold start alone can take 458 to 1,435 ms (see `add-opentelemetry`), so the
  300 ms p95 may fire for reasons unrelated to a release on a quiet stage.
  Review the dashboard after a few weeks.
- Anyone can send `X-Greeter-Synthetic: true`, which removes a request from the
  availability SLI, and many 4xx responses lower the error ratio. The route
  throttle bounds both.

## Synthetic traffic

These senders mark every request with `X-Greeter-Synthetic: true`:

- the Synthetics canary of the observability module, which the Terraform root
  composes;
- the post-deploy smoke checks: `bin/smoke`, which CD runs after each deploy and
  restore, and the `@smoke` Cucumber steps;
- the deployed load test, `perf/load.rb`, which `perf/http_bench.rb` runs when
  `GREETER_BASE_URL` is set.

For these requests the service:

- tags the log line `synthetic = true` (filter it out of user dashboards), and
- records their greeting counts under a `synthetic#` key prefix in DynamoDB, so
  synthetic greetings never inflate real per-guest counts.

## Which version is deployed?

Every response from the function carries `X-Greeter-Version` (the
`greeter-http` release, e.g. `0.5.20`) and `X-Greeter-Core-Version` (the bundled
`greeter-core`). Read them with a real request, sending the synthetic marker so
it never touches real counts:

```
curl -si "$BASE/greetings" -H 'Content-Type: application/json' \
  -H "Idempotency-Key: $(uuidgen)" -H 'X-Greeter-Synthetic: true' \
  -d '{"name":"version probe"}' | grep -i '^x-greeter-'
```

The `@smoke` Cucumber scenario in `features/version_headers.feature` does the
same on a deployed stage. Only `POST /greetings` is routed in API Gateway, so a
request for any other path or method (for example `GET /nope`) is answered by
API Gateway itself without invoking the function, and carries no version
headers.

## Kill switch: disable the counter without a redeploy

`GREETER_COUNTER_ENABLED=false` (set on the Lambda function's environment, no
redeploy needed) makes the service **greet but not count** — it stops all
DynamoDB access and reports the count as `null`. Use it if DynamoDB is degraded
or costs spike. The cold-start banner logs `backend=disabled` so it is obvious
in the logs which mode is live. Set the variable back to `true` (or remove it)
to resume counting.

## Rollback

When a deploy goes bad, in rough order of preference:

1. **Flip the kill switch (fastest, no deploy).** If the problem is the counter
   / DynamoDB, set `GREETER_COUNTER_ENABLED=false` on the function and the
   service keeps greeting while you investigate.

2. **Apply the previous release's zip with Terraform.** Each `v*` tag publishes
   the Lambda zip `greeter-http-<tag>.zip` and its `.sha256` as GitHub Release
   assets. CD never rolls prod back by itself: follow "Roll back prod" in
   `docs/runbooks/adopt-terraform.md` ("Deploy and roll back with Terraform").
   It packages the previous release with `bin/package-lambda <previous>`, which
   verifies the checksum (and still takes an older release's tarball), plans
   the root at the failed release's commit with that zip and
   `release_tag=<previous>`, gates the plan with `bin/tf-plan-check --release`,
   and applies the saved plan. For stage, use the same steps with stage's
   backend and tfvars.

   Confirm the running version afterwards: the `x-greeter-version` response
   header and the cold-start log line `[greeter-http] version=<previous>` show
   the previous version. Watch the alarms clear.

3. **A failed apply.** Terraform does not undo a partial apply. The release
   gate passes only an update of the function's code, so a failed apply leaves the
   function on the old or the new code and nothing else changed. Plan, gate and
   apply again as in (2). A bad release is fixed forward with a new patch tag:
   the tag of an immutable release cannot be reused.

### Automatic restore of stage (`restore-stage`)

Every release is proven against the shared acceptance suite before prod. The CD
run goes `resolve` -> `deploy-stage` -> `gate`; the gate runs the suite from
`greeterhq/greeter-acceptance` against `stage` (its URL comes from the suite's
own configuration, not from this repository). The `k6` job then load-tests
stage (see SLOs), and the `zap` job scans it. If the gate, the `k6` job or the
`zap` job **fails**:

- `deploy-prod` never starts, so no prod approval is requested, and nothing is
  announced to the acceptance ledgers.
- `restore-stage` runs. It reads the http version the stage ledger last recorded
  (`bin/last-good-release`), packages that release with `bin/package-lambda`
  (the zip, or an older release's tarball, verified against its `.sha256`),
  plans the Terraform root at the failed release's commit with that package,
  gates the plan with `bin/tf-plan-check --release`, applies the saved plan,
  and runs `bin/smoke` against the root's `api_endpoint` output.
- The run **always ends red**, even when the restore worked: the last step is
  "Fail the run (stage was restored)" and names the failed and restored versions.
  Prod is never touched.

`restore-stage` only runs when `deploy-stage` succeeded and the gate, `k6` or
`zap` result is `failure`. If one is cancelled or skipped, stage stays on the
candidate.

When the restore refuses, nothing is deployed (all of these checks run before
AWS credentials are configured) and stage stays on the failed release. The step
"Read the last good release from the stage ledger" prints one line:

| Message (after `last-good-release:`) | Meaning | What to do |
| --- | --- | --- |
| `ledger unreadable (...)` | The ledger could not be fetched, was too large, or is not a JSON object. | Check `https://raw.githubusercontent.com/greeterhq/greeter-acceptance/ledger-stage/deployed.json`, then restore by hand (rollback option 2). |
| `ledger schema "..." is not greeterhq.deployed.v1` | The ledger format changed. | Update `bin/last-good-release` for the new schema, or restore by hand. |
| `ledger environment "..." is not stage` | Wrong ledger branch. | Check the ledger URL constant in `bin/last-good-release`. |
| `ledger has no recorded http version` | The acceptance repository has not recorded an http release for stage yet. | Restore by hand. |
| `recorded http version "..." is invalid (expected vX.Y.Z)` | The ledger holds something that is not a release version. | Fix the ledger; restore by hand. |
| `... is the failed version; restoring would redeploy the failed version` | The ledger already records the failed release (for example a re-run). | Restore by hand to the release before it. |

A checksum mismatch (`bin/package-lambda` fails, before any credentials), a
plan the release gate refuses, or a failed smoke after the restore also fails
the job; in each case treat stage as unhealthy and use rollback option 2.

### Post-rollback checks

- `error_pct` (query above) returns to baseline.
- `p95` back under budget.
- `CanarySuccessAlarm` returns to OK.
- If a `greeter-core` bump was the suspect, the by-version query shows the
  previous version handling traffic again.
