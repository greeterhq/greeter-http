# Design

## Context

See proposal.md for motivation. Current state:

- The EMF metrics from `add-opentelemetry` are in the namespace
  `greeterHQ/greeter-http`: `Requests` (Count) and `Duration` (Milliseconds), with
  the dimension sets `[Service, Synthetic]` and `[Service, Synthetic, Outcome]`.
  `Outcome` is `created` (201), `replayed` (200), `client_error` (other 4xx) or
  `server_error` (5xx). `Synthetic` is `"true"` or `"false"`. There is no stack
  dimension, so dev and prod, which share one account and region (eu-west-2,
  account 757721680185), write to the same series. This change adds one.
- `infra/template.yaml` has `Http5xxAlarm` (API Gateway `5xx`, counts synthetic
  traffic), `HttpLatencyP95Alarm` (API Gateway `Latency`, extended statistic p95,
  60 s period, 5 periods, threshold parameter `Latencyp95ThresholdMs`, default
  1000) and the canary alarm, all publishing to `PagingTopic`.
- `.github/workflows/cd.yml`: `resolve` -> `can-i-deploy-stage` -> `deploy-dev` ->
  `gate` (acceptance suite, `uses:`). After the gate: `can-i-deploy-prod` ->
  `deploy-prod` (environment `prod`), `announce-stage`, `record-stage`. `restore-dev`
  runs when `deploy-dev` succeeded and `gate` failed, then `record-restore`.
- The dev smoke step resolves the URL with
  `aws cloudformation describe-stacks ... Outputs[?OutputKey=='ApiBaseUrl']`.
- The API route throttle is 25 requests per second, burst 50 (`RouteThrottleRate`,
  `RouteThrottleBurst`).
- `ci.yml` has a weekly schedule (`17 6 * * 1`) and a `notify-docs` job that sends
  `docs-refresh` to greeter-docs; greeter-docs reads this repository's files.
- `bin/iam-check` inspects only the `GreeterFunction` execution role's `Policies`
  block in `infra/template.yaml`, with one exception (the X-Ray statement). This
  change does not alter that role and leaves the script unchanged.

## Goals / Non-Goals

**Goals:**
- One file defines the SLOs; everything else is checked against it or reads an
  export of it.
- Each stack's alarms and dashboard read only that stack's metrics.
- Page on fast budget burn, ticket on slow burn, with both a long and a short
  window so a recovered incident stops paging quickly.
- A release that breaches either SLO under load never reaches prod approval.

**Non-Goals:**
- Generating the template from `docs/slos.yaml`. The template holds literals and a
  spec compares them (Decision 6).
- Per-environment SLO objectives. One file, one set of numbers.

## Decisions

### 1. `docs/slos.yaml`

```yaml
schema: greeterhq.slos.v1
service: greeter-http
slos:
  - name: availability
    description: Non-synthetic POST /greetings requests that do not return 5xx; 4xx counts as available. One stack at a time ($STACK is the stack an alarm lives in or a report is run for).
    objective: 0.999
    window_days: 28
    sli:
      namespace: greeterHQ/greeter-http
      metric: Requests
      total:
        dimensions: { Service: greeter-http, Stack: $STACK, Synthetic: "false" }
      bad:
        dimensions: { Service: greeter-http, Stack: $STACK, Synthetic: "false", Outcome: server_error }
    alarms:
      - { name: fast-burn, severity: page,   burn_rate: 14.4, long_window_minutes: 60,  short_window_minutes: 5 }
      - { name: slow-burn, severity: ticket, burn_rate: 6,    long_window_minutes: 360, short_window_minutes: 30 }
  - name: latency_p95
    description: p95 latency over all requests, measured at API Gateway. API Gateway cannot tell synthetic or failed requests apart, so this SLO includes them.
    objective: 300
    unit: ms
    percentile: 95
    window_days: 28
    sli:
      namespace: AWS/ApiGateway
      metric: Latency
      statistic: p95
    alarm:
      threshold_ms: 300
```

The error budget is `1 - objective` = `0.001`. An alarm's error-ratio threshold is
`burn_rate * (1 - objective)`: `0.0144` for 14.4x, `0.006` for 6x. The file never
stores a threshold that can be derived.

### 2. The `Stack` dimension (change to `request-telemetry`)

- `OpenTelemetryTelemetry` reads `GREETER_STACK_NAME` from its injected `env:` at
  construction (`unknown` when unset or empty) and adds `Stack` next to
  `Service` on every EMF line. The dimension sets become `[Service, Stack,
  Synthetic]` and `[Service, Stack, Synthetic, Outcome]`. The attributes
  `RackApp` passes (`Synthetic`, `Outcome`) do not change, nor does the port.
- `infra/template.yaml` sets `GREETER_STACK_NAME: !Ref AWS::StackName` on
  `GreeterFunction`.
- Series recorded before this change have no `Stack` dimension and are invisible to
  the new alarms. The alarms start empty, which `notBreaching` treats as OK, and
  the 28-day SLI fills in over four weeks.
- Existing specs that pin the old dimension sets
  (`spec/adapters/open_telemetry_telemetry_spec.rb`, the EMF examples) are edited
  with the owner's authorisation.

### 3. Burn-rate alarms

Four `AWS::CloudWatch::Alarm` resources (`FastBurn1hAlarm`, `FastBurn5mAlarm`,
`SlowBurn6hAlarm`, `SlowBurn30mAlarm`), each a metric-math alarm:

```yaml
Metrics:
  - Id: ratio
    Label: error ratio
    Expression: IF(total > 0, FILL(errors, 0) / total, 0)
    ReturnData: true
  - Id: errors
    ReturnData: false
    MetricStat:
      Metric: { Namespace: greeterHQ/greeter-http, MetricName: Requests,
                Dimensions: [{ Name: Service, Value: greeter-http },
                             { Name: Stack, Value: !Ref AWS::StackName },
                             { Name: Synthetic, Value: 'false' },
                             { Name: Outcome, Value: server_error }] }
      Period: 3600
      Stat: Sum
  - Id: total
    ReturnData: false
    MetricStat:
      Metric: { Namespace: greeterHQ/greeter-http, MetricName: Requests,
                Dimensions: [{ Name: Service, Value: greeter-http },
                             { Name: Stack, Value: !Ref AWS::StackName },
                             { Name: Synthetic, Value: 'false' }] }
      Period: 3600
      Stat: Sum
Threshold: 0.0144
ComparisonOperator: GreaterThanThreshold
EvaluationPeriods: 1
DatapointsToAlarm: 1
TreatMissingData: notBreaching
```

`Outcome=server_error` has no datapoints until the first 5xx, hence `FILL(errors, 0)`.
`total` missing (no traffic) leaves the expression without data, which
`notBreaching` treats as OK; `IF(total > 0, ..., 0)` covers a literal zero. The
window is the alarm period with one evaluation period: 3600 s (1h), 300 s (5m),
21600 s (6h), 1800 s (30m).

### 4. Composite alarms

`FastBurnPageAlarm`: `ALARM("<1h>") AND ALARM("<5m>")`. `SlowBurnTicketAlarm`:
`ALARM("<6h>") AND ALARM("<30m>")`. Rules use `!Sub` with the alarm resources, so
names stay generated. Both publish to `PagingTopic` on ALARM and OK, as asked.
`PagingTopic` is the only topic, so a ticket-severity alarm lands where pages do;
the descriptions start with `PAGE` and `TICKET` so a subscription filter or a
person can tell them apart. The four window alarms have no actions, so a
composite fires once.

### 5. Latency alarm

`HttpLatencyP95Alarm` is unchanged except `Latencyp95ThresholdMs` defaults to
`300` (from 1000). A template cannot read a file, so the spec in Decision 7 checks
that the default and the alarm threshold equal `latency_p95.objective`. The SLI is
API Gateway p95 over all requests, as `docs/slos.yaml` says.

### 6. Dashboard

`AWS::CloudWatch::Dashboard`, `DashboardName: !Sub ${AWS::StackName}-slo`
(`greeter-http-dev-slo`, `greeter-http-prod-slo`), body built with `!Sub` and
widgets, with every availability query filtered on `Stack` = `${AWS::StackName}`:

| Widget title | Type | What |
|---|---|---|
| `Availability SLI (28d)` | single value | `1 - FILL(errors,0)/total`, 28-day range, period set to the time range |
| `Error budget remaining (28d)` | single value | `100 * (1 - (FILL(errors,0)/total) / 0.001)` % |
| `Burn rate` | time series | 1h and 6h burn rates, `(errors/total) / 0.001`, with lines at 14.4 and 6 |
| `Latency p95` | time series | `AWS/ApiGateway` `Latency` p95 with an annotation at 300 ms |

### 7. The generator spec

`spec/slo/` reads `docs/slos.yaml` and the template (CloudFormation short tags
load as plain strings, as `spec/infra/template_telemetry_spec.rb` does; `!Ref
AWS::StackName` reads as `AWS::StackName`) and fails on any difference: four
thresholds (`burn_rate * (1 - objective)`, compared to 1e-9), four periods (window
minutes * 60), the latency threshold and parameter default, the namespace and
dimension sets of every query with `$STACK` standing for the stack reference, and
the dashboard's budget constant. It also runs the same check on fixture templates
with one value changed, so "rspec fails on disagreement" is itself tested. The
helper lives in `spec/support/`, like the repo-trace helpers.

### 8. `bin/slo-export` and `perf/k6/slo.js`

- `bin/slo-export` (standard-library Ruby) reads `docs/slos.yaml` and writes
  `perf/k6/slos.json` as pretty-printed JSON with a trailing newline. With
  `--stdout` it prints instead, so a spec can compare without writing. The output
  is deterministic (keys in file order). A spec fails when the committed
  `perf/k6/slos.json` differs from `bin/slo-export --stdout`, naming the command to
  run. This replaces a vendored YAML parser: k6 loads the JSON with
  `JSON.parse(open('./slos.json'))`.
- Scenarios: `warmup` (a few iterations per VU, tag `phase:warmup`, no thresholds)
  and `measure` (`constant-arrival-rate`, 10 iterations per second, 60 s,
  `preAllocatedVUs` 10, tag `phase:measure`). 600 measured requests stay under
  the route throttle of 25 per second. The warm-up absorbs the cold starts that a
  deploy just caused.
- Every request: `X-Greeter-Synthetic: true`, a fresh `Idempotency-Key` (uuid),
  a fresh valid name, `Content-Type: application/json`.
- `http.setResponseCallback(http.expectedStatuses({ min: 200, max: 499 }))`, so 4xx
  is not failed. A custom `Rate` `server_errors` counts status >= 500.
- Thresholds: `http_req_duration{phase:measure,expected_response:true}: ['p(95)<300']`
  and `server_errors{phase:measure}: ['rate<=0.001']`, with 300 and 0.001 taken from
  the JSON. A `checks` threshold (`rate>0.99`, status 200 or 201) fails the run if
  the throttle (429) or a misconfigured URL leaves it measuring nothing.
- 600 requests make `rate<=0.001` mean "zero 5xx" (one 5xx is 0.17%).

### 9. `cd.yml` changes

New job:

```yaml
  k6:
    name: SLO load test (k6)
    needs: [resolve, deploy-dev, gate]
    runs-on: ubuntu-latest
    permissions:
      contents: read
    env:
      K6_NO_USAGE_REPORT: 'true'
    steps:
      - uses: actions/checkout@v5
      - name: Check the stage URL is https
        env: { API_URL: '${{ needs.deploy-dev.outputs.api_url }}' }
        run: |
          case "${API_URL}" in
            https://?*) ;;
            *) echo "::error::the dev API URL from deploy-dev is not an https:// URL"; exit 1 ;;
          esac
      - uses: grafana/setup-k6-action@c47136d33d365efbeb9ae7266908b5dcf98cdece   # v1.3.0
        with: { k6-version: '2.4.0' }
      - uses: grafana/run-k6-action@54385d2a25c222a08b4a3aec6b653b8fb370a1ed     # v1.6.0
        env: { GREETER_BASE_URL: '${{ needs.deploy-dev.outputs.api_url }}' }
        with: { path: perf/k6/slo.js }
```

`deploy-dev` gets a job output so `k6` needs no AWS access (finding S2, option A):

```yaml
  deploy-dev:
    outputs:
      api_url: ${{ steps.smoke.outputs.api_url }}
```

The "Smoke dev" step (id `smoke`) already reads the stack's `ApiBaseUrl` output into
`url` for `bin/smoke`; it also writes `api_url=${url}` to `$GITHUB_OUTPUT`, after
its existing check that the value is neither empty nor `None`. A failed smoke
fails `deploy-dev`, so `k6` never runs against an unverified stage. The job has no
environment, no `id-token` permission and no AWS step, because nothing in it needs
them; `needs` values reach the shell only through `env:`.

The SHAs are the commits of the tags `v1.3.0` and `v1.6.0`, confirmed by the owner.
`k6-version: '2.4.0'` pins the k6 binary (S3) and `K6_NO_USAGE_REPORT` turns off
the usage report (S4).

Changed jobs (the existing specs that pin these are edited, with the owner's
authorisation):

| Job | Change |
|---|---|
| `deploy-dev` | job output `api_url` from the smoke step (see above) |
| `restore-dev` | `needs: [resolve, deploy-dev, gate, k6]`; `if: always() && needs.deploy-dev.result == 'success' && (needs.gate.result == 'failure' \|\| needs.k6.result == 'failure')`; the final message says the release failed the gate or the SLO load test |
| `can-i-deploy-prod` | `needs: [resolve, gate, k6]` |
| `deploy-prod` | `needs: [resolve, gate, k6, can-i-deploy-prod]` |
| `announce-stage` | `needs: [resolve, gate, k6]` |
| `record-stage` | `needs: [resolve, gate, k6]` |

`announce-prod` and `record-prod` follow `deploy-prod`. When the gate fails, `k6`
is skipped and the existing restore path runs unchanged. When the gate passes and
`k6` fails, `restore-dev` runs, `record-restore` records the restored version, and
`can-i-deploy-prod`, `deploy-prod`, `announce-stage` and `record-stage` are skipped,
so the release is neither approved, announced nor recorded in stage. The header
comment of `cd.yml` is updated.

### 10. `bin/slo-report` and the reporting code

Hexagonal split, with the AWS client built only in `bin/slo-report`:

- Port `Ports::MetricsReader` with `sum(namespace:, metric:, dimensions:, from:,
  to:, period:)` and `percentile(namespace:, metric:, dimensions:, percentile:,
  from:, to:)`, plus a `MetricsUnavailable` error.
- Adapter `Adapters::CloudWatchMetricsReader.new(client:)` over
  `GetMetricData` (paged), mapping every `Aws::CloudWatch::Errors::ServiceError` to
  `MetricsUnavailable`. The client is injected; the adapter never constructs it.
- Use case `Application::BuildSloReport.new(slos:, stack:, metrics_reader:, clock:)`.
- `bin/slo-report` loads `docs/slos.yaml`, takes the stack from `SLO_STACK_NAME`
  (it fails with a message when unset), replaces `$STACK` in the dimensions,
  builds `Aws::CloudWatch::Client`, calls the use case, and writes
  `tmp/slo-report.json` only on success.

Figures: `error_ratio(w) = bad(w) / total(w)`; `sli = 1 - error_ratio(28d)`;
`budget_remaining = 1 - error_ratio(28d) / (1 - objective)` (it can go negative
when the budget is overspent); `burn_rate_Nh = error_ratio(Nh) / (1 - objective)`.
Windows are read at 3600 s resolution over 28 days, 300 s over 6 hours and 60 s
over 1 hour, and summed. When a window has no requests, the figures that depend on
it are `null`. The latency entry has `objective` 300, `sli` = the 28-day p95 in
milliseconds, and `null` for `budget_remaining` and both burn rates, because a
percentile threshold has no event budget. The latency query has no `Stack`
dimension (API Gateway publishes by `ApiId`), so the report takes the API id from
`SLO_API_ID` and fails when it is unset. The workflow sets it from
`vars.PROD_API_ID` (section C, value `dhsuw1brrc`), which keeps the role at
`GetMetricData` only: it cannot call CloudFormation to find the id. When the latency
query returns no datapoints, the id is wrong or the API is gone, so `bin/slo-report`
exits 1 with an error naming `SLO_API_ID` and writes no report, instead of
reporting a `null` latency.

`aws-sdk-cloudwatch` is added to the `Gemfile` in the `development` group (held at
`~> 1.149.0`, `require: false`) so the Lambda bundle does not carry it: SAM's Ruby
build skips the `development` and `test` groups, which a proof in a clean copy
confirmed (`sam build`, then no `aws-sdk-cloudwatch-*` directory under
`.aws-sam/build`). A `tools` group would have shipped the gem. `ci.yml`'s release
check "Check the Lambda bundle has no test gem" is extended to fail if the gem is
in the build, so a later change of group cannot ship it unnoticed.

### 11. Weekly workflow

`.github/workflows/slo-report.yml`: `on: schedule` (cron `23 6 * * 1`, an hour
after the CI weekly run starts) and `workflow_dispatch`; top-level
`permissions: {}`; one job with `id-token: write` and `contents: read` and **no
`environment`** (an environment changes the OIDC `sub` claim, which the trust
policy fixes to `repo:greeterhq/greeter-http:ref:refs/heads/main`). Steps:
checkout, `ruby/setup-ruby` (bundler cache), `aws-actions/configure-aws-credentials`
with `role-to-assume: ${{ vars.AWS_SLO_REPORT_ROLE_ARN }}`, `bin/slo-report` with
`SLO_STACK_NAME` and `SLO_API_ID` set in `env:` from `vars.PROD_STACK_NAME` and
`vars.PROD_API_ID`, and
`actions/upload-artifact` (`name: slo-report`, `path: tmp/slo-report.json`,
`if-no-files-found: error`). It uses no secret. **Every action is pinned by a
40-character commit SHA** (unlike the other workflows, which pin by tag): the apply
resolves each SHA from the GitHub API for the version in the comment and records
the tag next to it.

### 12. Existing specs edited

Edited with the owner's authorisation, to match the new behaviour:
`spec/workflows/cd_workflow_spec.rb` (the `restore-dev` needs and `RESTORE_IF`,
the `deploy-prod` and `announce-stage` needs), `spec/workflows/pact_cd_spec.rb`
(`can-i-deploy-prod` and `record-stage` needs),
`spec/adapters/open_telemetry_telemetry_spec.rb` (EMF dimension sets and `Stack`),
and `spec/architecture_spec.rb`, which gets `CloudWatchMetricsReader` in
`CONCRETE_ADAPTERS`. `bin/iam-check` and `spec/bin/iam_check_spec.rb` are not
changed: the script covers only the `GreeterFunction` execution role, and this
change does not alter that role. The new policies are pinned by
`spec/infra/slo_iam_spec.rb` instead (see "Policy spec" below).

### Policy spec

`spec/infra/slo_iam_spec.rb` parses `infra/cd-deploy-policy.json`,
`infra/slo-report-policy.json` and `infra/slo-report-trust-policy.json` and compares
each with the exact expected content: for the CD policy, the `CloudWatchAlarms`
statement's seven actions on `*`, `CloudWatchSloDashboard` and
`CloudWatchListDashboards` as in section A, and the other statements unchanged
(a frozen copy of their JSON in a spec fixture, so any edit shows); for the two
report files, the single statement of section B. Any extra action, resource,
statement or condition fails with the file and the item named. The spec also runs
the same comparison on fixture copies with one extra item each, so the failure path
is tested.

## Risks / Trade-offs

- [300 ms p95 may be unreachable] Init Duration alone is 458 to 1,435 ms (mean 670 ms,
  see `add-opentelemetry`). On a low-traffic stage, cold starts can push the API
  Gateway p95 above 300 ms, so the latency alarm and the k6 threshold could fire
  for reasons unrelated to a release. The k6 warm-up reduces this for the gate; the
  alarm has no such protection. Review the first weeks of the dashboard.
- [k6 measures from a GitHub runner] Its `http_req_duration` includes network time
  from the runner to eu-west-2, so it is not API Gateway latency. A breach can be
  network noise; the run has 600 requests and no retry.
- [Latency alarm includes synthetic and failed requests] API Gateway has no
  synthetic dimension and the `Latency` metric covers all responses, so the latency
  SLO is not "successful requests only". `docs/slos.yaml` says so.
- [The ticket alarm pages] Both composites publish to `PagingTopic`, as asked. A
  ticket-severity alarm will notify the same subscribers as a page.
- [New `Stack` series start empty] Until the new function version runs, the
  alarms see no data, and the 28-day SLI takes four weeks to fill. During that time
  a stack with no traffic cannot page.
- [Stale `slos.json`] Forgetting `bin/slo-export` leaves k6 on old numbers; a spec
  fails the build instead.
- [k6 throttling] More than 25 requests per second returns 429; the load is 10 per
  second. A shared stage under other load could still throttle, which the `checks`
  threshold turns into a failure.
- [Restore on a flaky breach] A false k6 breach restores dev to the last good
  release and fails the run. Accepted: a hard gate was asked for.
- [Unproven IAM] The CD policy additions come from the CloudFormation resource
  types and the AWS permissions reference, not a live deploy (the same caveat as
  `infra/cd-deploy-policy.md`).
- [Three `*` Resources] `cloudwatch:ListDashboards`, `cloudwatch:PutCompositeAlarm`
  (CD role) and `cloudwatch:GetMetricData` (report role) have no narrower scope.
  `bin/iam-check` does not look at these files, so `spec/infra/slo_iam_spec.rb` is
  what stops them growing.
- [Wrong or recreated API id] `PROD_API_ID` is a hand-set variable. If it is wrong,
  `bin/slo-report` fails the weekly run (exit 1, naming `SLO_API_ID`) rather than
  writing a report with an empty latency.

## Security considerations

Reviewed by reading this change's artifacts against the current `cd.yml`,
`infra/template.yaml`, `infra/cd-deploy-policy.json`, `bin/iam-check` and the
existing specs (no `#security-review` skill is installed here). Severity is for
this repository. Findings that need code have a task. The owner has decided
every finding; each decision is recorded in the table and in the finding.

| # | Severity | Finding | Status |
|---|---|---|---|
| S1 | High | The availability SLI is blind to failures that emit no EMF line | Accepted, with mitigation (tasks 4.6, 1.14 and 9.1) |
| S2 | Medium | The `k6` job holds the CD deploy role's credentials while third-party action code runs | Decided: option A, tasks 7.1 and 7.4 |
| S3 | Medium | `grafana/setup-k6-action` installs the latest k6 unless told otherwise | Decided: `k6-version: '2.4.0'`, task 7.1 |
| S4 | Low | k6 sends an anonymous usage report | Decided: `K6_NO_USAGE_REPORT: 'true'`, task 7.1 |
| S5 | Low | YAML loaded with an unsafe loader could construct objects | Tasks 3.2 and 8.3 |
| S6 | Low | The report role's trust covers every workflow on `main`, and `GetMetricData` on `*` shows all metrics in the account | Accepted; branch protection on `main` is already in place |
| S7 | Low | `cloudwatch:PutCompositeAlarm` on `*` lets the CD role create alarms with actions on any resource | Accepted, same class as the existing `PutMetricAlarm` |
| S8 | Low | `X-Greeter-Synthetic` is client-controlled, and 4xx counts as available, so unauthenticated traffic can dilute the SLI | Accepted |
| S9 | Low | A flood against the public dev API during the k6 run fails the gate and restores dev | Accepted (fails closed) |
| S10 | Info | `GREETER_STACK_NAME` falls back to `unknown`, which hides a missing variable as "no data" | Covered by task 1.2 |
| S11 | Info | Any principal with `cloudwatch:PutMetricData` could write series into `greeterHQ/greeter-http` | Accepted |

**S1. The SLI cannot see failures that produce no EMF line.** The EMF line is
written by the function after it handles a request. A timeout, an out-of-memory
kill, a crash in init, or a 5xx produced by API Gateway itself writes none. In a
total outage no `Requests` datapoint arrives, `total` is missing, and both burn-rate
alarms see no data and stay OK (`notBreaching`). The existing `Http5xxAlarm`
(API Gateway `5xx`) and the canary alarm do see those failures and must stay
unchanged as the backstop. Task 4.6 keeps them, task 1.14 pins them with a spec,
and task 9.1 states the limit in `docs/observability.md`. **Decision (owner):** no
third alarm. Status: accepted, with mitigation.

**S2. The `k6` job must not run third-party code with the deploy role.** As first
designed, the job assumed `AWS_DEPLOY_ROLE_ARN` (`greeter-http-cd-deploy`, which
can create IAM roles and Lambda functions) to read the stack output, and the
credentials would have stayed in the job's environment while `setup-k6-action` and
`run-k6-action` ran. Pinning the actions by commit stops tampering with the pinned
commit, not a bug in it, and k6 executes `perf/k6/slo.js`. **Decision (owner):
option A.** `deploy-dev` exposes the dev API URL it already resolves for its
smoke step as the job output `api_url`, and the `k6` job reads
`needs.deploy-dev.outputs.api_url`. The `k6` job has no
`aws-actions/configure-aws-credentials` step, no `id-token` permission, no
environment and `permissions: contents: read` only. The `slo-load-gate`
scenarios "k6 runs after the gate against the dev stack" and "The k6 job holds
only what it needs" are updated, with new scenarios "deploy-dev exposes the API
URL" and "The k6 job has no AWS credentials" (tested in `cd_workflow_spec.rb`,
task 1.9). The URL crosses a job boundary, so the `k6` job checks it starts with
`https://` before use. Tasks 7.1 and 7.4.

**S3. The k6 binary is not pinned.** `setup-k6-action` installs the latest k6
release when `k6-version` is not set, so pinning the action's commit does not pin
the code that runs in the pipeline. **Decision (owner):** `setup-k6-action` is
given `k6-version: '2.4.0'`. Task 7.1.

**S4. k6 usage report.** k6 sends anonymous usage data to Grafana unless
`K6_NO_USAGE_REPORT=true`. **Decision (owner):** the `k6` job sets
`K6_NO_USAGE_REPORT: 'true'`. Task 7.1.

**S5. YAML loading.** `bin/slo-export`, `bin/slo-report` and the spec helper read
repository files, but `YAML.load` and `YAML.unsafe_load` can build arbitrary
objects from a crafted file. Tasks 3.2 and 8.3 require `YAML.safe_load_file`, and
task 1.14 checks the source of both scripts.

**S6. Report role trust and scope.** The `sub` condition fixes the branch, not the
workflow, so any workflow in this repository that runs on `main` with `id-token:
write` can assume the role. A manual dispatch from another branch has a different
`sub` and is refused. The role can read every CloudWatch metric in the account and
region, not only this service's, because `GetMetricData` has no resource-level
permission. It is read-only with a one-hour session. **Decision (owner):**
accepted as written. Branch protection on `main` is already in place, so a workflow
cannot reach `main` without review.

**S7. `PutCompositeAlarm` on `*`.** A composite alarm can carry actions (SNS,
Systems Manager). The CD role can already do the same through `PutMetricAlarm` on
`*`, so this is not a new class of exposure. The deploy role is the existing
trust boundary; its OIDC trust is unchanged by this change.

**S8. Spoofable synthetic header and diluted SLI.** Anyone can send
`X-Greeter-Synthetic: true`, which removes their requests from the SLI, and anyone
can send many 4xx requests, which are counted as available and lower the error
ratio, so real 5xx errors can take more traffic to cross a burn-rate threshold. The
route throttle (25 per second) bounds the effect. Both follow from the SLO
definition you gave (4xx counts as available) and are accepted.

**S9. Gate denial by flooding.** The dev API is public. Load during the 60-second
k6 run can add latency or 429s and fail the gate, which fails the run and restores
dev. This fails closed (no promotion), so it is a nuisance, not an escalation.

**S10 and S11.** `GREETER_STACK_NAME` comes from the template, not from a request.
A function deployed without it writes `Stack=unknown` and the stack's alarms see no
data; task 1.2 checks the template sets it. The Lambda role has no
`cloudwatch:PutMetricData`; the metrics enter only through log lines, so only
principals with that action in the account could forge series.

**S7 to S11:** accepted as written (owner decision).

**Checked, no finding:** the report and the SLO file contain no secrets; the
workflows use no secret, and `run` bodies take no event or `needs` expression
(specified and tested); EMF lines come from the adapter's `JSON.generate`, so a
request value cannot add a top-level `_aws` key to a log line; the report workflow
has only `id-token: write` and `contents: read`, no environment, and every action
pinned by SHA; the three new IAM policies are pinned by `spec/infra/slo_iam_spec.rb`
against any extra grant; `bin/slo-report` maps SDK errors so no `Aws::` text or
credential reaches its output; the dashboard names are fixed ARNs, so a renamed stack
fails the deploy and does not widen access.

## AWS-side changes you must make yourself

Nothing here is applied by this change or by CD. Account `757721680185`, region
`eu-west-2`, as in `infra/cd-deploy-policy.json`. The apply commits the policy
files; you attach and create.

### A. Update the policy on `greeter-http-cd-deploy`

Three changes to `infra/cd-deploy-policy.json`, then re-attach it
(`aws iam put-role-policy --role-name greeter-http-cd-deploy --policy-name
greeter-http-cd-deploy --policy-document file://infra/cd-deploy-policy.json`)
**before the first deploy of this change**: a deploy without them fails with
`AccessDenied` on `cloudwatch:PutCompositeAlarm` or `cloudwatch:PutDashboard`. The
`k6` job reads the stack output with the role's existing
`cloudformation:DescribeStacks` and needs nothing new.

1. The existing `CloudWatchAlarms` statement gains `cloudwatch:PutCompositeAlarm`
   (AWS documents that this action must have `*` scope,
   https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/permissions-reference-cw.html):

```json
{
  "Sid": "CloudWatchAlarms",
  "Effect": "Allow",
  "Action": [
    "cloudwatch:PutMetricAlarm",
    "cloudwatch:PutCompositeAlarm",
    "cloudwatch:DeleteAlarms",
    "cloudwatch:DescribeAlarms",
    "cloudwatch:TagResource",
    "cloudwatch:UntagResource",
    "cloudwatch:ListTagsForResource"
  ],
  "Resource": "*"
}
```

2. New statement for the two dashboards (dashboard ARNs have no region):

```json
{
  "Sid": "CloudWatchSloDashboard",
  "Effect": "Allow",
  "Action": [
    "cloudwatch:PutDashboard",
    "cloudwatch:GetDashboard",
    "cloudwatch:DeleteDashboards"
  ],
  "Resource": [
    "arn:aws:cloudwatch::757721680185:dashboard/greeter-http-dev-slo",
    "arn:aws:cloudwatch::757721680185:dashboard/greeter-http-prod-slo"
  ]
}
```

3. New statement for listing (the action has no resource type):

```json
{
  "Sid": "CloudWatchListDashboards",
  "Effect": "Allow",
  "Action": ["cloudwatch:ListDashboards"],
  "Resource": "*"
}
```

The dashboard names come from `DashboardName: !Sub ${AWS::StackName}-slo`, so they
are exact only while the stacks are named `greeter-http-dev` and `greeter-http-prod`
(as `vars.DEV_STACK_NAME` and `vars.PROD_STACK_NAME` are).

### B. Create the read-only role `greeter-http-slo-report`

The apply commits `infra/slo-report-trust-policy.json` and
`infra/slo-report-policy.json`; you create the role from them. It assumes the
GitHub OIDC provider already exists in the account (the CD role uses it):
`arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com`.
Check with `aws iam list-open-id-connect-providers`.

`infra/slo-report-trust-policy.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub": "repo:greeterhq/greeter-http:ref:refs/heads/main"
        }
      }
    }
  ]
}
```

`infra/slo-report-policy.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadSloMetrics",
      "Effect": "Allow",
      "Action": ["cloudwatch:GetMetricData"],
      "Resource": "*"
    }
  ]
}
```

Create it with:

```bash
aws iam create-role --role-name greeter-http-slo-report \
  --assume-role-policy-document file://infra/slo-report-trust-policy.json \
  --max-session-duration 3600
aws iam put-role-policy --role-name greeter-http-slo-report \
  --policy-name greeter-http-slo-report \
  --policy-document file://infra/slo-report-policy.json
```

`cloudwatch:GetMetricData` supports no resource-level permission and no condition
key that narrows the namespace, so `*` is the narrowest possible Resource. This is
an accepted finding (the repository rule is no `*` in Action or Resource), pinned
by `spec/infra/slo_iam_spec.rb`. The trust policy has no environment in
`sub` because the weekly workflow uses no GitHub environment. The role ARN is
`arn:aws:iam::757721680185:role/greeter-http-slo-report`.

### C. GitHub repository settings

- Add the Actions variable `AWS_SLO_REPORT_ROLE_ARN` =
  `arn:aws:iam::757721680185:role/greeter-http-slo-report`.
- `PROD_STACK_NAME` already exists and is the stack the weekly report covers.
- Add the Actions variable `PROD_API_ID` = `dhsuw1brrc`, the prod HTTP API's id
  (the first label of the prod stack's `ApiBaseUrl` host,
  `https://<id>.execute-api.eu-west-2.amazonaws.com`). To re-check it:
  `aws cloudformation describe-stacks --stack-name greeter-http-prod --region eu-west-2
  --query "Stacks[0].Outputs[?OutputKey=='ApiBaseUrl'].OutputValue" --output text`.
- Nothing for `k6`: it uses no AWS credentials, variable or environment.

### D. Outside AWS

- greeter-docs: read `docs/slos.yaml` (schema `greeterhq.slos.v1`) when it refreshes.
  The existing `docs-refresh` dispatch already fires on main and weekly.

## Open points

These are assumptions this design made, answerable later without changing the
specs unless noted:

- The latency entry of `bin/slo-report` has `null` budget and burn rates. If you
  want a budget for latency (for example, the share of 5-minute periods with p95
  under 300 ms), that changes `slo-report` and `docs/slos.yaml`.
- The API id for the report's latency entry comes from a repository variable
  (`PROD_API_ID`, section C). If the prod API is ever recreated, the variable must
  be updated, or the weekly report fails and names `SLO_API_ID`.
- `aws-sdk-cloudwatch` goes in the `development` group, held at `~> 1.149.0` so
  `aws-sdk-core` stays at the version the function ships (owner decision).
