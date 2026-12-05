# Proposal

## Why

The service now emits per-request `Requests` and `Duration` metrics split by
`Synthetic` and `Outcome` (change `add-opentelemetry`), but nothing states what
"good" is, alarms on it, or stops a release that makes it worse. The only latency
alarm uses an arbitrary 1,000 ms threshold, and the only availability signal is
an API Gateway 5xx alarm that counts synthetic traffic. The metrics also carry no
stack dimension, so dev and prod write to the same series. Wave 1 needs written
SLOs, per-stack burn-rate alerting on them, and a release check that fails before prod.

## What Changes

- Add a `Stack` dimension to the EMF metrics: its value is the environment
  variable `GREETER_STACK_NAME`, which `infra/template.yaml` sets to
  `!Ref AWS::StackName`. The dimension sets become `[Service, Stack, Synthetic]`
  and `[Service, Stack, Synthetic, Outcome]`.
- Add `docs/slos.yaml`, the single source of truth for two SLOs: availability
  (99.9% non-5xx over a rolling 28 days, non-synthetic `POST /greetings`, 4xx
  counts as available) and latency (p95 < 300 ms at API Gateway, over all
  requests). It holds the objective, window, SLI definition and alarm settings. A
  spec, `bin/slo-export` (which writes `perf/k6/slos.json` for k6) and greeter-docs
  read it.
- In `infra/template.yaml`, add multi-window burn-rate alarms on the EMF metrics,
  each filtered on `Stack` = its own stack: fast burn 14.4x over 1h and 5m (page)
  and slow burn 6x over 6h and 30m (ticket). Each window is a metric-math alarm on
  the error ratio; each pair is joined by an `AWS::CloudWatch::CompositeAlarm`
  with AND, publishing to `PagingTopic`. `HttpLatencyP95Alarm` stays as the latency
  alarm and takes its threshold (300 ms, down from 1,000 ms) from `docs/slos.yaml`.
- Add an `AWS::CloudWatch::Dashboard` named `<stack>-slo` with SLI, error budget
  remaining and burn rate.
- Add `perf/k6/slo.js` with thresholds for both SLOs, and a `k6` job in `cd.yml`
  after the acceptance gate and before prod. A breach fails the job, which fails
  the pipeline, withholds prod approval and restores dev.
- Add `bin/slo-report` and a weekly workflow that runs it with read-only OIDC
  (no GitHub environment, every action pinned by commit SHA) and uploads
  `tmp/slo-report.json` as the artifact `slo-report`. Commit the role's policies
  as `infra/slo-report-trust-policy.json` and `infra/slo-report-policy.json`.
- Update `infra/cd-deploy-policy.json` (`cloudwatch:PutCompositeAlarm`, two
  dashboard statements) and add `spec/infra/slo_iam_spec.rb`, which pins that
  policy and the two report-role policy files to exactly the permissions they
  need. `bin/iam-check` is not changed: it covers only the function role.
- Update `docs/observability.md` (the `Stack` dimension, the SLOs, the dashboard
  and the report).
- List in `design.md` every AWS-side change the owner must make, with the full
  JSON and ARNs.
- No **BREAKING** HTTP changes. The pipeline gains a required job: a release that
  fails the k6 check is no longer promoted.

## Capabilities

### New Capabilities
- `slo-definitions`: `docs/slos.yaml` as the single source of truth, the k6
  export, and the spec that keeps the template in line with the file.
- `slo-alerting`: burn-rate alarms, composite alarms, the latency alarm and the
  dashboard.
- `slo-load-gate`: the k6 script and the `k6` job that gates promotion to prod.
- `slo-report`: `bin/slo-report`, its report format and errors, and the weekly
  workflow.
- `slo-iam-policies`: the exact contents of the CD role's new CloudWatch
  permissions and of the report role's two policies, checked by a spec.

### Modified Capabilities
- `request-telemetry`: the EMF metrics gain the `Stack` dimension, and the function
  is told its stack name.
- `acceptance-gated-release`: a failed SLO load test stops promotion to prod,
  restores dev and keeps the release unannounced, as a failed gate does.
- `pact-provider-verification`: `can-i-deploy` for prod, `record-stage` and the
  restored-dev record follow the same sequence with the `k6` job in it.
- `synthetic-traffic`: the k6 script is a repository tool that marks every
  request as synthetic.

## Non-goals

- No change to the HTTP contract, `openapi.yaml`, the Pact interactions or the
  metrics' names and the `Synthetic` and `Outcome` dimensions of `add-opentelemetry`.
- No per-route SLOs, no multi-region, no per-environment objectives.
- No automatic remediation beyond the existing restore of dev; no change to the
  prod rollback.
- No Grafana Cloud or paid k6 use; k6 runs on the GitHub runner.
- No change to `bin/iam-check`: its scope is the `GreeterFunction` execution role,
  and this change does not alter that role.
- No changes to the greeter-docs repository or to AWS from this change; the
  owner's steps are listed in `design.md`.

## Impact

- Repos: greeter-http. **greeter-core is not affected** (not reopened,
  subclassed or vendored). greeter-docs must start reading `docs/slos.yaml` (the
  owner does that there).
- New files: `docs/slos.yaml`, `perf/k6/slo.js`, `perf/k6/slos.json`,
  `bin/slo-export`, `bin/slo-report`, `lib/greeter_http/ports/metrics_reader.rb`,
  `lib/greeter_http/application/build_slo_report.rb`,
  `lib/greeter_http/adapters/cloudwatch_metrics_reader.rb`,
  `.github/workflows/slo-report.yml`, `infra/slo-report-trust-policy.json`,
  `infra/slo-report-policy.json`, `spec/infra/slo_iam_spec.rb`, spec files and
  fixtures.
- Changed files: `lib/greeter_http/adapters/open_telemetry_telemetry.rb`,
  `infra/template.yaml`, `.github/workflows/cd.yml`, `infra/cd-deploy-policy.json`
  and `.md`, `Gemfile` and `Gemfile.lock` (`aws-sdk-cloudwatch`, owner-reviewed),
  `docs/observability.md`, and the existing specs that pin the changed behaviour
  (`spec/workflows/cd_workflow_spec.rb`, `spec/workflows/pact_cd_spec.rb`,
  `spec/adapters/open_telemetry_telemetry_spec.rb`, `spec/architecture_spec.rb`),
  edited with the owner's authorisation.
- AWS: the CD role's policy, a read-only IAM role for the weekly workflow and a
  GitHub variable; all the owner's to apply.
- Risks: a 300 ms p95 may sit below the cold-start-heavy latency of a low-traffic
  stage (see `design.md`); k6 measures from a GitHub runner, not at API Gateway;
  the new `Stack` series start empty.
