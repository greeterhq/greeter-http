# Design

## Context

See proposal.md for the two findings. Current state, read from the repository:

- `infra/template.yaml` declares the parameter `Latencyp95ThresholdMs` (default 300 since
  `add-slos`) and `HttpLatencyP95Alarm` has `Threshold: !Ref Latencyp95ThresholdMs`.
  The alarm has `AlarmActions` and `OKActions` of `PagingTopic`.
- No workflow, script, `samconfig` or doc passes a value for that parameter
  (`grep -rn Latencyp95ThresholdMs` finds only the template, `spec/support/slo_check.rb`,
  the six `spec/fixtures/slo/template-*.yaml` fixtures, `spec/slo/template_alerting_spec.rb`
  and `docs/observability.md`; the rest are `add-slos` planning files).
- `spec/support/slo_check.rb` reads the latency threshold as the template's value, or
  the parameter default when the alarm uses the parameter, and compares it with the
  latency SLO's `objective`.
- `docs/slos.yaml` gives the latency SLO both `objective: 300` and `alarm.threshold_ms: 300`.
- `infra/slo-report-trust-policy.json` fixes `sub` to `repo:greeterhq/greeter-http:ref:refs/heads/main`;
  `spec/support/slo_iam_check.rb` holds the same string as its golden value.
- The `slo-alerting`, `slo-definitions` and `slo-iam-policies` capabilities exist only as
  deltas of the active change `add-slos`; `openspec/specs/` does not have them yet.

## Goals / Non-Goals

**Goals:**
- A deploy to an existing stack changes the latency alarm threshold to 300.
- A parameter that can freeze the threshold cannot come back unnoticed.
- The weekly report role accepts the token GitHub sends.

**Non-Goals:**
- Changing the burn-rate alarms, the dashboard or any other threshold.
- Changing the SLO objective, or making the latency threshold differ by stack.
- Changing the report role's permissions or the weekly workflow.
- Applying anything in AWS. The owner steps are listed in tasks.md.

## Decisions

### 1. A literal threshold, not a parameter

`HttpLatencyP95Alarm` gets `Threshold: 300` and the parameter is removed. Alternatives:

- *Keep the parameter and pass `--parameter-overrides` in CD.* Rejected: it adds a second
  place that must agree with `docs/slos.yaml`, and the bug returns for any parameter
  added later and left out of the overrides.
- *Keep the parameter and add `UsePreviousValue: false` handling.* SAM CLI has no such
  switch for a single parameter.

The literal follows the pattern the burn-rate alarms already use: the template holds
the number and a spec compares it with `docs/slos.yaml`. Removing a parameter is safe for
CloudFormation: the stack's stored value for it is dropped on the next update.

### 2. The check compares `threshold_ms`

`SloCheck` expects the alarm's `Threshold` to be a number equal to
`slos.latency_p95.alarm.threshold_ms`. A reference (the parameter, or anything else)
fails and names the alarm. The check also fails when `Parameters` contains
`Latencyp95ThresholdMs`, with a message naming it and saying why (a deploy keeps its old
value). `objective` and `threshold_ms` are both 300 today; comparing with `threshold_ms`
is exact about which field is the alarm setting.

### 3. The immutable subject, exact

`sub` becomes `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`
(the form with the owner id and the repository id), taken from the subject GitHub sends,
as the owner reported. The condition stays `StringEquals` with the same two keys, so a
wildcard stays a failure. The old form stays in `spec/infra/slo_iam_spec.rb` as a value
that must fail. A repository that is renamed or transferred keeps its ids, so this subject
does not change with the name; recreating the repository would change the repository id and
need a new subject.

### 4. Order against `add-slos`

The three modified requirements exist only in `add-slos`. Archive `add-slos` first,
so its capabilities reach `openspec/specs/`, then archive this change. Archiving this
change first would fail on "requirement not found".

### 5. Docs

`infra/slo-report-role.md` replaces the subject in its Trust bullet and gains an
"Apply a trust change" section with the one command that updates an existing role:
`aws iam update-assume-role-policy --role-name greeter-http-slo-report --policy-document file://infra/slo-report-trust-policy.json`.
`aws iam create-role` is not repeated for an existing role. `docs/observability.md` names
the 300 ms threshold without the parameter.

## Risks / Trade-offs

- [The deployed alarm changes on the next release] The dev and prod alarms move from 1000 to
  300 ms on the first deploy after this change. On a quiet stage, cold starts can reach 458 to
  1,435 ms, so the page can fire for reasons unrelated to a release (already a risk in
  `add-slos`). The change makes the alarm match the SLO, as intended.
- [A hard-coded threshold] A different value per stack is no longer possible without
  editing the template. Accepted: one SLO file, one set of numbers.
- [The trust policy and the repository id] If the repository is recreated, the subject
  changes and the report fails with the same error. The spec failure message names both
  the value found and the value expected, and the role doc says where the ids come from.
- [Order of owner steps] Updating the trust policy before the next release is enough to
  fix the report; the alarm needs a deploy. They are independent.
- [Delta against an unarchived change] See Decision 4. If `add-slos` is archived with
  edits, these deltas must be re-read against the archived text before archiving.
