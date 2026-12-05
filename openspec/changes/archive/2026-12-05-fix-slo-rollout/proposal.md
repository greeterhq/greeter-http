# Proposal

## Why

Two defects showed up in the v0.5.25 rollout of `add-slos`. The dev and prod stacks
still alarm on latency at 1000 ms, because `sam deploy` on an existing stack keeps
the previous value of a template parameter, so the new default of 300 never reached
`HttpLatencyP95Alarm`. And the weekly SLO report workflow fails with "Not authorized
to perform sts:AssumeRoleWithWebIdentity", because this repository sends GitHub's
immutable OIDC subject and the report role's trust policy names the old form.

## What Changes

- **Latency threshold.** Remove the `Latencyp95ThresholdMs` parameter from
  `infra/template.yaml` and set `Threshold: 300` directly on `HttpLatencyP95Alarm`.
  The alarm keeps its `PagingTopic` alarm and OK actions (the backstop of finding S1
  in `add-slos`). A stack that already exists takes the new threshold on the next deploy
  because there is no parameter left to keep.
- **The template check.** `spec/support/slo_check.rb` compares the alarm's literal
  `Threshold` with `alarm.threshold_ms` of the latency SLO in `docs/slos.yaml`, and it
  fails when a `Latencyp95ThresholdMs` parameter appears in the template again.
- **Trust policy.** In `infra/slo-report-trust-policy.json`, the `sub` condition
  becomes exactly `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`,
  the immutable subject GitHub sends (the repository has `use_immutable_subject: true`).
  The operator stays `StringEquals` and `aud` stays `sts.amazonaws.com`.
  `spec/infra/slo_iam_spec.rb` and its helper expect the new subject and reject the old
  `repo:greeterhq/greeter-http` form.
- **Docs.** `infra/slo-report-role.md` gets the new subject in its Trust bullet and an
  "Apply a trust change" section with the `aws iam update-assume-role-policy` command.
  `docs/observability.md` stops naming the parameter.
- **Owner steps** (not run by this change): update the role's trust policy in AWS, and
  confirm the alarm threshold after the next deploy.

No **BREAKING** change. Removing the parameter is safe: no workflow, script or
`samconfig` passes an override for it.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

These three capabilities are defined by the change `add-slos`, which is not archived yet.
The deltas below are written against that text, so `add-slos` must be archived
before this change.

- `slo-alerting`: the requirement "The latency SLO keeps HttpLatencyP95Alarm" says the
  alarm's threshold is a literal `300`, that the template has no latency threshold
  parameter, and that the alarm still notifies `PagingTopic`.
- `slo-definitions`: the requirement "The template's alarm thresholds match docs/slos.yaml"
  compares the alarm's literal threshold with `threshold_ms`, and fails on a reappearing
  parameter.
- `slo-iam-policies`: the requirement "The report role trusts only this repository's main
  branch" names the immutable subject, and the old subject fails the spec.

## Impact

- `infra/template.yaml`, `infra/slo-report-trust-policy.json`, `infra/slo-report-role.md`,
  `docs/observability.md`.
- Test support and tests, written by the owner with the guard open:
  `spec/support/slo_check.rb`, `spec/support/slo_iam_check.rb`,
  `spec/fixtures/slo/template-*.yaml`, `spec/slo/template_slo_check_spec.rb`,
  `spec/slo/template_alerting_spec.rb`, `spec/infra/slo_iam_spec.rb`.
- AWS: the trust policy of the role `greeter-http-slo-report` (owner step). No other AWS
  change; the next deploy updates the alarm in both stacks.
