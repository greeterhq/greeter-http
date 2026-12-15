# Tasks

Files under `spec/` and `features/` can be edited only while the owner has opened
the test-edit gate described in `bin/guard-test-edits`. `features/` has no
reference to the dev stack, so group 1 touches only `spec/`. No requirement or
scenario slug changes in this change. `docs/observability.md` is edited by
`rename-dev-to-stage` (its task 2.10), see design.md. Task 1.5 comes from
security finding T2; its example carries no `requirement:` tag, like the
existing security checks in `spec/workflows/cd_workflow_spec.rb`.

## 1. Red tests (specs under spec/ expect the new names)

- [x] 1.1 In `spec/support/slo_iam_check.rb`, change the dashboard ARN `arn:aws:cloudwatch::757721680185:dashboard/greeter-http-dev-slo` in `DASHBOARDS` to `greeter-http-stage-slo`. Verify: `bundle exec rspec spec/infra/slo_iam_spec.rb` fails in "the-dashboard-statement-is-exact" with `lacks the resource arn:aws:cloudwatch::757721680185:dashboard/greeter-http-stage-slo`.
- [x] 1.2 In `spec/fixtures/slo/cd-deploy-policy-others.json`, change the four `greeter-http-dev` patterns (CloudFormation stack, S3, IAM role, DynamoDB table) to `greeter-http-stage`, leaving everything else byte for byte. Verify: `bundle exec rspec spec/infra/slo_iam_spec.rb` also fails in "other-statements-of-the-cd-policy-are-untouched", naming the changed statements.
- [x] 1.3 In `spec/adapters/open_telemetry_telemetry_spec.rb`, change `greeter-http-dev` to `greeter-http-stage` in the two examples. Stays green: each example sets the value it expects. Verify: `bundle exec rspec spec/adapters/open_telemetry_telemetry_spec.rb` passes.
- [x] 1.4 Rename `spec/fixtures/cold_start/before-dev.txt` to `before-stage.txt` with `git mv`, change the header line of it and of `after-above.txt`, `after-too-few.txt`, `after-unparsable.txt` and `after-within.txt` from `greeter-http-dev-GreeterFunction-1InZLkwnskyH` to `greeter-http-stage-GreeterFunction-1InZLkwnskyH`, and in `spec/bin/cold_start_gate_spec.rb` point `before_report` at `before-stage.txt` and reword the comment to "before-stage.txt is a 7-day baseline report (91 cold starts, mean 670.1 ms)" (design.md D3). Stays green: the gate ignores the header line. Verify: `bundle exec rspec spec/bin/cold_start_gate_spec.rb` passes.
- [x] 1.5 (T1, T2) Add `spec/infra/cd_deploy_policy_names_spec.rb`, with an example that collects every `Resource` in `infra/cd-deploy-policy.json` containing `greeter-http` and expects exactly this set: `arn:aws:cloudformation:eu-west-2:757721680185:stack/greeter-http-stage/*` and `.../stack/greeter-http-prod/*`, `arn:aws:s3:::greeter-http-stage-*` and `...-prod-*`, `arn:aws:iam::757721680185:role/greeter-http-stage-*` and `...-prod-*`, `arn:aws:dynamodb:eu-west-2:757721680185:table/greeter-http-stage-*` and `...-prod-*`, `arn:aws:cloudwatch::757721680185:dashboard/greeter-http-stage-slo` and `...-prod-slo`, and `arn:aws:sns:eu-west-2:757721680185:greeter-http-*`. Verify: `bundle exec rspec spec/infra/cd_deploy_policy_names_spec.rb` fails, listing the five `greeter-http-dev` resources as extra and the five stage resources as missing.
- [x] 1.6 Run `bundle exec rspec spec/infra spec/adapters spec/bin/cold_start_gate_spec.rb` and record that the only failures are the two in `spec/infra/slo_iam_spec.rb` from tasks 1.1 and 1.2 and the one from task 1.5, each an expectation failure naming a stage or dev resource.

## 2. Implementation

- [x] 2.1 In `infra/cd-deploy-policy.json`, change the five `greeter-http-dev` resources to `greeter-http-stage`: `stack/greeter-http-dev/*`, `arn:aws:s3:::greeter-http-dev-*`, `role/greeter-http-dev-*`, `table/greeter-http-dev-*` and `dashboard/greeter-http-dev-slo`. Verify: `bundle exec rspec spec/infra/slo_iam_spec.rb spec/infra/cd_deploy_policy_names_spec.rb` passes and `ruby -rjson -e 'JSON.parse(File.read("infra/cd-deploy-policy.json"))'` exits 0.
- [x] 2.2 In `infra/cd-deploy-policy.md`, change `greeter-http-dev` (stacks, lines 5 and 100), `greeter-http-{dev,prod}-*` (DynamoDB and IAM roles), the dashboard `greeter-http-dev-slo` and "the first dev deploy" to stage. Verify: `grep -niE '(^|[^[:alnum:]])dev([^[:alnum:]]|$)' infra/cd-deploy-policy.md` prints nothing.
- [x] 2.3 In `infra/template.yaml`, change the comment "so dev and prod stacks" (near the table name) and "so dev and prod do not collide (greeter-http-dev / greeter-http-prod ...)" (near the canary name) to stage. Verify: `git diff main -- infra/template.yaml` changes comment lines only, `sam validate -t infra/template.yaml` passes, and `bundle exec rspec spec/infra spec/slo` passes.
- [x] 2.4 Confirm that `bin/cold-start-gate` needs no change. Verify: `grep -niE 'dev|stage|greeter-http' bin/cold-start-gate` prints nothing and `bundle exec rspec spec/bin/cold_start_gate_spec.rb` passes.

## 3. Security (the deploy policy names only greeter-http-stage and greeter-http-prod)

- [x] 3.1 (T1, T2) Confirm the policy's `greeter-http` resources: `ruby -rjson -e 'JSON.parse(File.read("infra/cd-deploy-policy.json"))["Statement"].flat_map { |s| Array(s["Resource"]) }.grep(/greeter-http/).each { |r| puts r }'`. Verify: the output is the set in task 1.5, nothing names `greeter-http-dev`, and `bundle exec rspec spec/infra/cd_deploy_policy_names_spec.rb` passes.
- [x] 3.2 (T3) Check that the policy and its frozen copy changed only by the rename: `git diff main -- infra/cd-deploy-policy.json spec/fixtures/slo/cd-deploy-policy-others.json | grep -E '^[-+] '`. Verify: there are five removed and five added lines in the policy and four of each in the fixture, and each added line equals its removed line with `greeter-http-dev` replaced by `greeter-http-stage`.

## 4. Verify and docs

- [x] 4.1 Run `bundle exec rspec`. Verify: it passes, including the trace check in `spec/trace_check_spec.rb`.
- [x] 4.2 Run `bundle exec cucumber`. Verify: it passes (no feature changed).
- [x] 4.3 Run `bundle exec rubocop`. Verify: no offences.
- [x] 4.4 Run `sam validate -t infra/template.yaml` and `openspec validate --all --strict`. Verify: both pass.
- [x] 4.5 Run `git grep -nI 'greeter-http-dev' -- . ':(exclude)docs/adr/**' ':(exclude)openspec/**' | grep -vE '/dev/null|rename-dev-to-stage|rename-dev-stack-references|^spec/infra/cd_deploy_policy_names_spec\.rb:10:'`. Verify: it prints nothing. Then run the grep of `rename-dev-to-stage` task 4.5 and confirm that no line it prints comes from a file this change owns.
- [x] 4.6 Run `grep -rniE '(^|[^[:alnum:]])dev([^[:alnum:]]|$)|DEV_' openspec/changes/rename-dev-stack-references/specs`. Verify: it prints nothing (none of this change's requirement names says dev). (`openspec/specs/` keeps the old text until this change is archived.)

## Workflow follow-up

- Card 7: T4 and T5 (design.md, Deferred) move with the CD role to the `github-oidc-role` Terraform module.
- At merge, the owner re-attaches the CD role's permissions policy from `infra/cd-deploy-policy.json` (design.md, Migration Plan step 1). This is an IAM change and is not done by the apply workflow.
- (T6) After re-attaching it, compare `aws iam get-role-policy --role-name greeter-http-cd-deploy --policy-name greeter-http-cd-deploy` with `infra/cd-deploy-policy.json`.
- Archive this change after review, so `openspec/specs/` takes the new text.
