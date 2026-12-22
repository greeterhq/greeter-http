## Context

See proposal.md for why. What exists today, read from the repository:

- `stage.tfvars` and `prod.tfvars` both set `function_memory_size = 256`. The
  value reaches the function through `module "api"` in `main.tf` as `memory_size`,
  and `variables.tf` declares `function_memory_size` with no default. The
  inventories of both environments record `MemorySize` 256.
- The Terraform test `function-configuration-matches-the-inventory.tftest.hcl`
  asserts `var.function_memory_size == 256` and equal to the inventory's
  `function.MemorySize`, for whichever tfvars file it runs with. The one example in
  `spec/infra/terraform_tests_spec.rb` that traces the scenario "Function
  configuration matches the inventory" runs the file once for stage and once for
  prod, and returns the environments that failed.
- The requirement "Every module input reproduces the live value" in
  `openspec/specs/terraform-stack/spec.md` says memory 256 for every input and has
  one exception, deletion protection (detect-drift design.md D6). The tfvars
  headers and a few comments say that every value is the live inventory value.
- ADR 0003 records a cold-start regression (mean Init Duration 1097.2 ms over 136
  cold starts) and lists the follow-up "measure `MemorySize` 512 against 256".
  `bin/cold-start-gate` treats fewer than 50 cold starts as `INSUFFICIENT`.
- `perf/load.rb` is a Ruby-thread load generator: `GreeterHttp::Perf::Load.run(base_url:,
  vus:, duration_s:, rate:)`. It sends `X-Greeter-Synthetic: true` on every request,
  uses a distinct guest per request, and paces the aggregate to `rate` requests a
  second. The stage API throttles at a rate of 25 and a burst of 50.
  `perf/cloudwatch_init_duration.rb` reads Init Duration from CloudWatch and is
  read-only; it needs AWS credentials, which the user has and the agent does not use.
- `apply.yml` (change `apply-on-merge`) is merged and has never run. This merge
  changes `infra/terraform/greeter-http/stage.tfvars`, a relevant path, so it is
  the first run. The stage CD role already allows `lambda:UpdateFunctionConfiguration`
  on the stage function, and the KMS grant statements Lambda needs
  (`infra/terraform/shared/policies/cd-deploy-stage.json`, statements
  `LambdaDeploy`, `KmsForLambda` and `KmsGrantForLambda`).

## Goals / Non-Goals

**Goals:** stage runs at 512 MB through the normal pull request, plan, merge and
apply path, with the spec, the test and the comments all saying so; and a
measurement plan with its decision rule written down before any figure exists.

**Non-Goals:** see proposal.md. Also out of scope: any change to prod, to the
inventory, to a tool or a workflow, and the measurement itself, which the user runs
after the merge.

## Decisions

### D1. Stage only, through the tfvars file

`stage.tfvars` sets `function_memory_size = 512` and `prod.tfvars` is untouched.
The variable and the module input already exist, so no variable, module or
`main.tf` expression changes; only comments do (D3). The comment above the line
names #73 and says the value differs from the inventory, for example
`# #73: 512 MB to compare with the 256 MB the inventory records.` `terraform fmt`
may realign neighbouring lines, and the implementation accepts what it prints.

Alternatives considered: a per-environment map in `main.tf` (a code change for a
value), and leaving stage at 256 and measuring in a copy of the stack (no copy
exists, and the stage canary and CD gate would not see it).

### D2. The spec, the test and its red run

The requirement text is 475 characters. Function memory is a second exception
beside deletion protection: 512 in stage and 256 in prod. Every other input still
equals the inventory. The title is unchanged, so the trace tag of the existing
example (`every-module-input-reproduces-the-live-value`) still holds, and the
scenario "Function configuration matches the inventory" keeps its title and its
tag `function-configuration-matches-the-inventory`. The other four scenarios are
copied unchanged into the delta.

The test file changes in one assertion. It becomes, in outline:

```hcl
condition = var.environment == "stage" ? var.function_memory_size == 512 : (
  var.function_memory_size == 256 &&
  var.function_memory_size == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.MemorySize
)
error_message = "function_memory_size must be 512 in stage, and 256, the inventory function memory, in prod."
```

The error message is the one place the old text "must be 256, the inventory
function memory" would become false. No other assertion changes, and no example is
added to `spec/infra/terraform_tests_spec.rb`.

The red run, before `stage.tfvars` changes, must fail for stage only: stage still
sets 256 against an assertion of 512, and prod still sets 256 against 256 and the
inventory. `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb -e 'uses the inventory function configuration'`
returns a failure hash whose only key is `stage`. The same check can be made by
running `terraform test -var-file=<env>.tfvars -filter=tests/function-configuration-matches-the-inventory.tftest.hcl`
for each environment after `terraform init -backend=false`. Neither command
reaches AWS.

### D3. Comments that would become false

Each is corrected in the same change, with the shortest text that names the
exception:

- `stage.tfvars`, lines 1 to 2: "the live values of every resource the root adopts.
  Every value below is taken from ../inventory/greeter-http-stage.json". It gains
  the exceptions: `function_memory_size` (#73) and, as the spec already says,
  `table_deletion_protection`. The header was already imprecise for deletion
  protection; naming only memory would leave a false sentence.
- `main.tf`, the header: "Every value comes from <environment>.tfvars, which
  records the live values in ../inventory/..., except the SLO inputs". It gains
  "and the stage function memory (#73)".
- `variables.tf`, the header: "Every value is set in <environment>.tfvars from
  ../inventory/greeter-http-<environment>.json, except lambda_zip, release_tag and
  root_ref". It gains the same exception.
- `variables.tf`, `variable "function_memory_size"`: "Memory of the live function,
  in MB." becomes "Memory of the function, in MB. Stage sets 512 (#73); prod keeps
  the live 256."

`prod.tfvars` keeps its header: for memory it is still true, and the file is not
touched. A search of the three files for the words "live", "inventory" and "256"
before the edit lists every candidate; the tasks say to run it.

### D4. The measurement

Question: does 512 MB cut the cold start enough to be worth its cost, on the same
function? The comparison is valid only if everything but memory is equal.

- **The same release at both sizes.** The apply changes `memory_size` only: it
  plans with the `release_tag` that state holds, so the code and its `CodeSha256`
  do not change. The user records the function's
  `CodeSha256` before the baseline and after the 512 run, and the two must be equal.
  **No release tag is cut between the two measurements.** CD runs on a release tag
  only, so nothing else deploys code to stage in between, and no other pull request
  that touches the Terraform is merged between them either.
- **The same load each time.** A one-off script under `tmp/` (ignored by git, never
  committed) calls `GreeterHttp::Perf::Load.run(base_url:, vus: 40, duration_s: 60,
  rate: 20)` from `perf/load.rb` against the stage endpoint. That is 40 callers, 20
  requests a second, 60 seconds, under the stage throttle of 25 a second. The
  script prints no guest name and no endpoint to a file that is kept.
- **Two runs 20 minutes apart.** The first request of each of the 40 callers can
  start a sandbox in the same moment, so one run can cause up to 40 cold starts
  (the throttle burst is 50). The gap lets idle sandboxes expire so the second run
  cold-starts again. Each pair of runs is made at both sizes.
- **At least 50 cold starts at each size**, the same floor as `bin/cold-start-gate`.
  A cold start is a REPORT line with an `Init Duration`. If a size has fewer than 50
  after its two runs, the user repeats pairs of runs, 20 minutes apart, at that size
  until it has 50, and records how many pairs each size took.
- **Figures from the Lambda REPORT lines**, not from the client: `Init Duration`
  (cold starts only), `Duration`, `Billed Duration` and `Max Memory Used`, read from
  the function's log group for the window of each run. `perf/cloudwatch_init_duration.rb`
  reports Init Duration. For each size the record holds the count, mean, p95
  and maximum of Init Duration, the same figures for `Billed Duration` with cold
  and warm calls kept apart, and `Max Memory Used`.
- **Order.** Baseline at 256 first, before the merge, because stage is at 256 until
  the apply. Then the merge, then the same steps at 512.
- **Baseline at 256, taken on 2026-12-22** after the rule of D5 was set. The runs
  started at 01:31:50 and 01:52:52 UTC: 79 cold starts in 2,415 calls, no failed
  request. Init Duration mean 1172.9 ms, p95 1315.6 ms, maximum 1907.4 ms. Billed
  Duration mean 2350.8 ms cold and 78.2 ms warm. Max Memory Used 129 MB.
  `CodeSha256` `Sy+4nTGD8X7QlfDb/qKAoFxBwlIgCRas/2X92VctbRg=`. The 200 ms rule
  therefore needs a mean Init Duration of 972.9 ms or less at 512.

### D5. The decision rule, set before measuring

**Keep 512 in stage** if both hold:

1. the mean Init Duration at 256 minus the mean Init Duration at 512 is 200 ms or
   more, over at least 50 cold starts at each size; and
2. the added compute cost is under 1 USD a month at the recorded traffic.

**Otherwise stage returns to 256**, by a new pull request (D6).

The added compute cost in USD a month is
`(Nc x (c512 x 0.5 - c256 x 0.25) + Nw x (w512 x 0.5 - w256 x 0.25)) x P`.
`Nc` is 834 cold calls and `Nw` is 45,678 warm calls a month: six times the five
days before 2026-12-22T01:26Z, which had 139 cold starts in 7,752 calls. `c` and
`w` are the mean `Billed Duration` in seconds of cold and warm calls at each size,
from the controlled load. Cold and warm are kept apart because the load has a
larger share of cold calls than normal traffic. 0.5 and 0.25 are the sizes in GB.
`P` is the x86 price per GB-second in eu-west-2 on the AWS Lambda pricing page on
the day of the calculation, recorded with that date. `Billed Duration` already
includes the init phase (AWS, since 2025-08-01), so Init Duration is never added to
it. The request charge is the same at both sizes and drops out.

The rule is fixed here and is not changed after a figure is seen. Prod changes only
in a later pull request. The numbers, the verdict and the date go into ADR 0003 in
that later change, replacing its follow-up line.

### D6. The rollout, after this change is archived

The archive happens on the branch, in the same pull request, before it merges
(apply-on-merge tasks). Everything below happens after that and is not a task.

1. **Baseline at 256**, before the merge: done, recorded in D4.
2. **Expected plan on the pull request.** Both plan checks run, because
   `stage.tfvars` is a relevant path. Stage shows one in-place update of the
   Lambda function, `module.api.aws_lambda_function.this`, changing `memory_size`
   only, with `plan-check: import 0, add 0, change 1, destroy 0`. Prod shows an
   empty plan, `plan-check: import 0, add 0, change 0, destroy 0`. Both end with
   `policy: pass`. If either plan holds anything else, the pull request is not
   merged.
3. **The merge starts `apply.yml`**, as the first real run of that workflow. Stage
   applies first: the gates pass, the digest equals the digest in the pull request's
   plan comment, and the saved plan is applied. The prod job then waits for its
   environment approval, which the maintainer gives, and its empty plan writes the
   notice and applies nothing. The existing sandboxes are replaced, so the first
   requests after the apply are cold starts. The user reads the stage job summary
   (`Applied stage: pull request #<number>, plan-digest <digest>.`), and the
   "Apply on merge" section of the runbook explains each stop. A stop applies
   nothing, and the recovery is a new pull request.
4. **Check the result**: stage `MemorySize` is 512 and `CodeSha256` is unchanged.
   The nightly drift run plans the root at the `root_ref` the apply wrote, so it
   reports no drift.
5. **Measure at 512** with the same steps, then apply D5.
6. **Rollback** is a new pull request that sets stage back to 256. The test and the
   requirement say 512 for stage, so that pull request reverses this change: the
   assertion, the exception in the requirement, and the comments. It is its own
   OpenSpec change, and its merge applies the stage update and an empty prod plan.
7. **A release tag cut from a commit before this merge** has a root whose
   `stage.tfvars` says 256. Its stage plan changes memory from 512 back to 256, and
   the stage deployment would do that. `bin/tf-plan-check --release` does not refuse
   it: read from the code, release mode passes any update of the function that does
   not touch `role`, so the plan gate prints `update memory_size, source_code_hash`
   in the job summary and passes. A tag from an older commit would therefore undo
   the 512 silently and end the comparison. **New tags must come from a later commit
   than this merge.** That is a rule for the maintainer, not a check; see Open
   questions.

## Risks / Trade-offs

- [The release-tag hazard of D6.7] A tag from an older commit sets stage back to
  256 and invalidates the 512 measurement. Mitigation: do not cut a tag between the
  baseline and the end of the 512 measurement, and cut later tags only from commits
  that contain this merge; check the CD "Plan gate (stage)" summary for
  `memory_size`.
- [The first real run of `apply.yml` fails] Nothing is applied after a failed gate,
  and stage stays at 256. Mitigation: the recovery in the runbook, a new pull
  request that touches the Terraform. A failure at the apply itself (a missing CD
  permission) is not expected, because the stage CD role allows
  `lambda:UpdateFunctionConfiguration` on the stage function.
- [Cold starts are fewer than 50 at a size] The comparison is not valid. Mitigation:
  repeat pairs of runs (D4).
- [Traffic in the window is not typical] Stage traffic is mostly the canary and the
  CD gates. Mitigation: the cost figure uses the call counts of five normal days
  (D5), not those of the load.
- [A rollback is a full change] It needs a test and a spec edit. This is accepted:
  the exception is recorded as a decision, not hidden in a tfvars value.

## Security considerations

Reviewed against the artifacts, `infra/terraform/shared/policies/cd-deploy-stage.json`,
`perf/load.rb`, `perf/cloudwatch_init_duration.rb`, the stage inventory and
`bin/tf-plan-check`. Each finding says what it is, what the change does about it,
and which task builds it. A finding with no task needs no repository code: the
load script is a one-off under `tmp/` and is not committed.

### S1. Permissions: nothing widens (task 3.1)

The stage CD role already holds `lambda:UpdateFunctionConfiguration` on the stage
function's ARN, and the statements `KmsForLambda` (`kms:Decrypt`, `kms:Encrypt`,
only via Lambda) and `KmsGrantForLambda` (`kms:CreateGrant`, only via Lambda, for
AWS resources). `infra/terraform/shared` is not touched, and no `*` is added to an
Action or a Resource. The action can change more than memory (role, environment,
layers), but that is the existing grant, and the plan gate and the digest check
bound what a merge may change; this change adds no new reach. Whether the KMS
statements suffice for a memory-only update is read from the policy and cannot be
proved offline. A gap would show at the apply, not at a gate (apply-on-merge design.md
D9). The plan is one in-place update of one resource, so a failure leaves stage at
256, and the fix is an IAM change in its own change. Task 3.1 reads the three
statements and stops if one is missing.

### S2. The load and the log reads must target stage (no repository code)

Neither tool pins its environment. `perf/cloudwatch_init_duration.rb`, run without
an argument, takes the function name from `terraform output` of whichever backend
the root was last initialised with (stage or prod), and its default AWS profile is
`greeter-dev`. The load script's base URL would come the same way from
`terraform output -raw api_endpoint`. A root initialised for prod, or a profile for
another account, would aim 20 requests a second at prod or read the wrong logs.
The rules for the user and for the one-off script (design.md D4):

- The command passes the stage API id literally, the `ApiId` in
  `infra/terraform/inventory/greeter-http-stage.json`. It never reads a URL from an
  initialised root.
- The function name is passed to every AWS call and script explicitly, as
  the stage `function_name` of `stage.tfvars`, never read from an initialised root.
- `AWS_PROFILE` is set explicitly, and the memory size of that stage function is
  read first. The load starts only if the read succeeds and shows the size under
  test, so a wrong account or a wrong size sends nothing.
- Every request carries `X-Greeter-Synthetic: true`, which `perf/load.rb` sends, at
  20 requests a second under the stage throttle of 25.

No task, because the script is not committed. The check is made at measurement.

### S3. The lock file stays untouched (tasks 2.2 and 3.5)

`terraform init` without `-lockfile=readonly` can rewrite `.terraform.lock.hcl`,
for example by adding hashes for the local platform. A changed lock file fails the
pull request's plan checks, and `apply.yml` stops at its tree step when the file
differs from the previous commit, so the merge would apply nothing. It is also the
provider supply-chain input. Every `terraform init` in the tasks uses
`-lockfile=readonly -input=false`, as `bin/tf-check` does, and task 3.5 checks that
the diff holds no lock file.

### S4. Nothing from the logs enters the public repository (task 3.2)

The repository and issue #73 are public. A raw REPORT line carries a request id
and, with tracing on, a trace id and a segment id, and the function log group also
holds hashed guest names. The rules: read REPORT lines only, with a filter pattern
(`Init Duration` for cold starts, `REPORT` for all), never the whole log group; keep
raw output under `tmp/` and delete it once the figures exist; publish only
aggregates (counts, means, p95, maximum, the sizes and the UTC windows). The ADR of
the later change and any comment on #73 hold no request id, trace id, ARN, account
id or function name. Task 3.2 searches the diff for `REPORT`, `RequestId` and
`TraceId` as well as for secrets.

### S5. The stage endpoint is public, so the throttle bounds the cost (task 3.4)

The stage API has `AuthorizationType` `NONE` and no API key, so anyone can call it.
Doubling memory doubles the price of every millisecond of every call there. The
worst case is bounded by the route throttle (rate 25, burst 50): the added compute
cost in a month cannot exceed `25 x 2,592,000 x (b512 x 0.5 - b256 x 0.25) x P`
with the measured mean billed durations `b` in seconds and the listed price `P`.
The decision rule of D5 uses the real traffic; this ceiling is accepted because the
throttle holds and prod does not change. The throttle must therefore not change in
this pull request. Task 3.4 checks that the diff of `stage.tfvars` holds only the
memory line and comments, so the throttle, the timeout, the layers and the
environment variables are untouched. The scenario "Logs, table and API stage settings
match the inventory" already pins the throttle at 50 and 25.

### S6. Prod stays isolated (tasks 1.1, 3.1 and 3.4)

Four controls hold prod at 256: `prod.tfvars` is untouched; the changed assertion
keeps the prod branch strict, 256 and equal to the inventory, so a stray 512 in
prod fails the test; the pull request's plan for prod must be empty (D6.2); and at
the merge the digest check requires the prod merge plan to equal the digest in the
pull request comment, which for an empty plan is the digest of no change. The prod
job waits for the environment approval before it plans, so the reviewer approves
without seeing the plan. That is safe only because of the digest check: an apply
that is not the reviewed one applies nothing. If the prod section of the plan
comment shows anything but an empty plan, the pull request is not merged. Task 1.1
checks that the prod branch of the assertion keeps both comparisons.

### S7. A release tag from an older commit undoes the change (rule, no task)

This is an integrity finding. `bin/tf-plan-check --release` passes a function update
that does not touch `role`, so a tag cut from a commit before this merge sets stage
back to 256 and nothing stops it (D6.7). The control is the rule that new tags come
only from a commit that holds this merge, and a look at the "Plan gate (stage)"
summary for `memory_size`. Making release mode refuse the change is a change to
`bin/` and its tests, outside this change (Open Questions).

### S8. The evidence must be attributable to a size (no repository code)

A decision taken on mixed data is a wrong decision. Every REPORT line states
`Memory Size: <n> MB`, so each figure counts only lines with the size under test (the
filter pattern for 512 includes `"Memory Size: 512 MB"`). The baseline window ends
before the stage job of the merge starts, and the 512 window starts after the stage
summary shows `Applied stage`. The UTC windows are recorded with the figures. The
one-off script of `perf/cloudwatch_init_duration.rb` has no memory filter and a
default window of 60 minutes, so the user adds both.

### S9. The test pins the variable, not the planned resource (accepted, no task)

The assertion reads `var.function_memory_size`. If `main.tf` stopped passing it to
the module the test would not notice. The control is the pull request's plan, which
must show one in-place update of the Lambda function changing `memory_size` (D6.2),
and the merge condition says so. A stronger assertion on the resource would change
more than the single assertion this change may touch, so it is accepted.

### S10. Logs, alarms and credentials (informational)

- The change adds nothing to a log. The first run of `apply.yml` prints only fixed
  `::error::` lines and masked `Error:` lines.
- During the apply and the load, the stage alarms (canary, p95 latency, burn rates)
  may enter ALARM. `alarm_email` is empty, so nobody is paged, and the alarm history
  is read against the recorded UTC windows, not as an incident.
- The measurement uses the user's own credentials. Reading logs and metrics needs
  read access only. The agent runs nothing that reaches AWS: it runs `terraform fmt`,
  `init -backend=false -lockfile=readonly`, `validate` and `test`, and the
  repository's checks. No email address, secret or token goes into any file.

## Open Questions

- Should `bin/tf-plan-check --release` refuse a change of `memory_size`? The brief
  for this change expected that it already did. It does not (D6.7). Making it refuse
  is a change to `bin/` and its tests, which this change does not make, so it is
  deferred without affecting the specs or tasks here; the rule "new tags only from a
  later commit" covers the gap meanwhile.
