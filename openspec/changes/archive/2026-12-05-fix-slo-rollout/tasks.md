# Tasks

Commit order: `test(fix-slo-rollout): red` first, then `fix(fix-slo-rollout): ...`.
Every example carries `requirement: '<slug>', scenario: '<slug>'` (slugs from the
headings in `specs/*/spec.md`). Group 1 is written by the owner with the guard open;
the apply step does not edit anything under `spec/` or `features/`, does not run
tests-open or tests-close, and does not touch `tmp/allow-test-edits`. Do not run
any `aws` command that changes anything; the owner's steps are group 5. Archive
`add-slos` before this change (design Decision 4).

## 1. Red tests (written by the owner)

- [x] 1.1 Update `spec/support/slo_check.rb`: the latency check compares the alarm's literal `Threshold` with `alarm.threshold_ms` of the latency SLO, fails when `Threshold` is not a number (a `Ref`), and fails when the template defines a `Latencyp95ThresholdMs` parameter. Update the six `spec/fixtures/slo/template-*.yaml` fixtures to a literal threshold and no parameter, and add a fixture template that still has the parameter.
- [x] 1.2 In `spec/slo/template_slo_check_spec.rb` tag the examples with the `slo-definitions` scenarios "Matching template passes", "A disagreeing latency threshold fails rspec" (literal `1000`), "The latency threshold is compared with threshold_ms" and "A reappearing latency threshold parameter fails rspec".
- [x] 1.3 In `spec/slo/template_alerting_spec.rb` replace the parameter expectations: "Threshold equals the objective" (literal `300`), "The template has no latency threshold parameter" and "The latency alarm still notifies PagingTopic".
- [x] 1.4 Update `spec/support/slo_iam_check.rb` and `spec/infra/slo_iam_spec.rb` to the immutable subject `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`: "The trust policy is exact" and "The old repository subject is rejected". The wildcard example of "A looser trust condition fails" keeps working.
- [x] 1.5 Run `bundle exec rspec`; verify the new and changed examples fail for the right reason (the template still has the parameter and a `Ref`; the trust file still has the old subject), nothing else fails, and `spec/trace_check_spec.rb:161` passes.
- [x] 1.6 Commit as `test(fix-slo-rollout): red` with the red output in the commit body.

## 2. Latency threshold

- [x] 2.1 In `infra/template.yaml` remove the `Latencyp95ThresholdMs` parameter and set `Threshold: 300` on `HttpLatencyP95Alarm`, keeping its `AlarmActions` and `OKActions` of `PagingTopic`. Verify the examples of tasks 1.2 and 1.3 pass.
- [x] 2.2 In `docs/observability.md` change the `HttpLatencyP95Alarm` row to name the threshold 300 ms (the latency SLO) without the parameter. Verify `spec/docs` passes.
- [x] 2.3 Run `grep -rn Latencyp95ThresholdMs` outside `openspec/` and `.git`; verify nothing is found outside `openspec/` and `spec/` (the tests that assert the parameter is gone name it).

## 3. Report role trust

- [x] 3.1 In `infra/slo-report-trust-policy.json` set `token.actions.githubusercontent.com:sub` to exactly `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`, under `StringEquals`, with `aud` unchanged. Verify the examples of task 1.4 pass.
- [x] 3.2 In `infra/slo-report-role.md` replace the Trust bullet's subject with the immutable one (and say it comes from the repository's immutable OIDC subject setting), and add the section "Apply a trust change": for a role that already exists, `aws iam update-assume-role-policy --role-name greeter-http-slo-report --policy-document file://infra/slo-report-trust-policy.json`, run by the owner, and that `create-role` is for a new role only.

## 4. Verify

- [x] 4.1 Run `bundle exec rubocop` and `bundle exec rspec`; verify no offenses and no failures.
- [x] 4.2 Run `sam validate --lint`, `bin/iam-check` and `bin/security-scan`; verify clean.
- [x] 4.3 Run `openspec validate fix-slo-rollout --strict --no-interactive`; verify it passes.

## 5. Owner steps (the owner runs these; the apply does not)

- [x] 5.1 After this change is merged, update the report role's trust policy: `aws iam update-assume-role-policy --profile adambonsu --role-name greeter-http-slo-report --policy-document file://infra/slo-report-trust-policy.json`. Then start the `slo-report` workflow by hand (`gh workflow run slo-report.yml --repo greeterhq/greeter-http`) and confirm it uploads the `slo-report` artifact.
- [x] 5.2 After the next release deploys to dev and prod, confirm the latency alarm threshold is 300 in both stacks: `aws cloudwatch describe-alarms --profile adambonsu --region eu-west-2 --alarm-types MetricAlarm --query "MetricAlarms[?contains(AlarmName, 'HttpLatencyP95Alarm')].[AlarmName,Threshold]" --output text`.
