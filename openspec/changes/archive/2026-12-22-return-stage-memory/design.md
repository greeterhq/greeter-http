## Context

See proposal.md for why. What exists today, read from the repository:

- Commit 0b31991 (`measure-memory-size`, PR #117) changed five files against 3cc1869:
  `stage.tfvars`, `main.tf`, `variables.tf`, the Terraform test
  `function-configuration-matches-the-inventory.tftest.hcl` and the main spec
  `openspec/specs/terraform-stack/spec.md`. Nothing else under `infra/terraform/greeter-http`,
  `docs/adr` or `openspec/specs/terraform-stack` differs from 3cc1869.
- Stage is live at 512 MB and its state records that. Prod is at 256 MB.
- The main spec holds the 512 text (requirement and one scenario). This change's
  delta restores the text of 3cc1869, so archiving it syncs the old text back.
- ADR 0003 ends the "Decision" part with "Accepted finding: cold-start regression",
  whose last sentence is "Follow-up (Phase 9): ..." and then "## Consequences".
  `spec/docs/adr_0003_spec.rb` and `spec/docs/adr_spec.rb` check headings and a few
  phrases, none of them that sentence.
- The stage CD role already allows `lambda:UpdateFunctionConfiguration` on the stage
  function (`infra/terraform/shared/policies/cd-deploy-stage.json`), and `apply.yml`
  has run for #117.

## Goals / Non-Goals

**Goals:** stage at 256 MB again, with the test, the spec, the comments and the ADR
all saying so, through the normal pull request, plan, merge and apply path; and the
measurement result recorded where the follow-up line was.

**Non-Goals:** see proposal.md. Also out of scope: any use of the finding outside the
rule, and any change to a tool or a workflow.

## Decisions

### D1. The verdict and the figures

The rule of `measure-memory-size` design.md D5, set before measuring: keep 512 in
stage if (1) the mean Init Duration at 256 minus the mean at 512 is 200 ms or more,
over at least 50 cold starts at each size, and (2) the added compute cost is under
1 USD a month at the recorded traffic. Otherwise stage returns to 256.

Both measurements were made on 2026-12-22 in stage, on the same release, with the
same load, and no request failed. Figures come from the Lambda REPORT lines.

| | 256 MB | 512 MB |
|---|---|---|
| Runs started (UTC) | 01:31:50 and 01:52:52 | 07:38:27 and 07:59:28 |
| Calls | 2415 | 2412 |
| Cold starts | 79 | 65 |
| Init Duration mean | 1172.9 ms | 1194.3 ms |
| Init Duration p95 | 1315.6 ms | 1331.2 ms |
| Init Duration max | 1907.4 ms | 1883.6 ms |
| Billed Duration mean, cold call | 2350.8 ms | 1790.2 ms |
| Billed Duration mean, warm call | 78.2 ms | 61.1 ms |
| Max Memory Used | 129 MB | 129 MB |

Differences and monthly totals are computed before rounding, so they can differ in the
last digit from a calculation on the figures shown.

- Condition 1 failed: the mean Init Duration was 21.3 ms longer at 512 MB, where a
  fall of 200 ms or more was needed. Both sizes have at least 50 cold starts.
- Condition 2 held: compute rises from 1383 to 2141 GB-seconds a month, which is
  0.0126 USD more at 0.0000166667 USD per GB-second (x86, eu-west-2, read on
  2026-12-22), under 1 USD.
- **Verdict: stage returns to 256 MB**, because the first condition failed. Prod
  stays at 256 MB.
- **Finding outside the rule:** the mean Billed Duration fell by 560.7 ms for a cold
  call and by 17.1 ms for a warm call at 512 MB. The cold gain comes after the init
  phase. The rule is not changed after the result. Using this finding needs a new
  change with its own rule, set before a new measurement.

### D2. The test goes back first, and fails for stage only

`function-configuration-matches-the-inventory.tftest.hcl` differs from 3cc1869 by two
lines only: the memory `condition` and its `error_message`. They are restored exactly:

```hcl
condition     = var.function_memory_size == 256 && var.function_memory_size == jsondecode(file("../inventory/greeter-http-${var.environment}.json")).function.MemorySize
error_message = "function_memory_size must be 256, the inventory function memory."
```

The restore is `git restore --source=3cc1869 --worktree -- <file>`, which changes the
working tree and not the index. The red run, before `stage.tfvars` changes, fails for
stage only: stage sets 512 against 256, and prod sets 256 against 256 and the
inventory. `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/infra/terraform_tests_spec.rb -e 'uses the inventory function configuration'`
returns a failure hash whose only key is `stage`, with the restored `error_message`
in its message. `terraform test -var-file=prod.tfvars -filter=...` passes. No
example is added to `spec/infra/terraform_tests_spec.rb`: the one that traces
`function-configuration-matches-the-inventory` already exists.

### D3. The Terraform files

- `stage.tfvars`: `function_memory_size = 256`, the comment `# #73: 512 MB to compare
  with the 256 MB the inventory records.` above it is removed, and
  `function_memory_size (#73)` leaves the header. The header keeps the exception for
  `table_deletion_protection`, as the spec already says, so lines 2 to 3 read:

  ```
  # Every value below is taken from ../inventory/greeter-http-stage.json, except
  # table_deletion_protection
  # (design.md D2 and D3 give the source of each). lambda_zip is not here: pass
  ```

  `terraform fmt` is run on the file and its output kept; with the comment gone it
  should realign `function_memory_size` as it was at 3cc1869.
- `main.tf` and `variables.tf`: restored exactly as at 3cc1869 with
  `git restore --source=3cc1869 --worktree -- <files>`. That removes the header
  corrections and the description "Memory of the function, in MB. Stage sets 512
  (#73); prod keeps the live 256." Both texts are true again once stage is at 256.
- `prod.tfvars` keeps its header and its value. Nothing else in the root changes.

### D4. ADR 0003

The sentence "Follow-up (Phase 9): measure `MemorySize` 512 against 256, then the
fallback designs in the add-opentelemetry design (build the tracer provider lazily,
require the OTel gems lazily, trim the collector config)." in "Accepted finding:
cold-start regression" is replaced, and nothing else in that paragraph changes, by:

> Follow-up (Phase 9): 512 MB was measured against 256 MB (see "Measured: memory
> 512 MB against 256 MB (#73)" below). The fallback designs in the add-opentelemetry
> design remain open: build the tracer provider lazily, require the OTel gems lazily,
> trim the collector config.

After that section and before `## Consequences`, a new section:

> ### Measured: memory 512 MB against 256 MB (#73)
>
> The rule was set before measuring (change `measure-memory-size`, design.md D5): keep
> 512 MB in stage only if the mean Init Duration falls by 200 ms or more, over at
> least 50 cold starts at each size, and the added compute cost is under 1 USD a month
> at the recorded traffic. Otherwise stage returns to 256 MB. Prod was 256 MB
> throughout.
>
> Measured on 2026-12-22 in stage, on the same release at both sizes, with the same
> load (40 callers, 20 requests a second, 60 seconds a run, two runs 20 minutes apart)
> and no failed request. Figures come from the Lambda REPORT lines. Differences and
> monthly totals are computed before rounding.
>
> - 256 MB, runs started 01:31:50 and 01:52:52 UTC: 79 cold starts in 2415 calls.
>   Init Duration mean 1172.9 ms, p95 1315.6 ms, max 1907.4 ms. Billed Duration mean
>   2350.8 ms cold, 78.2 ms warm. Max Memory Used 129 MB.
> - 512 MB, runs started 07:38:27 and 07:59:28 UTC: 65 cold starts in 2412 calls.
>   Init Duration mean 1194.3 ms, p95 1331.2 ms, max 1883.6 ms. Billed Duration mean
>   1790.2 ms cold, 61.1 ms warm. Max Memory Used 129 MB.
>
> Verdict: stage returns to 256 MB. The mean Init Duration was 21.3 ms longer at 512 MB,
> so the first condition failed. The second held: compute rises from 1383 to 2141
> GB-seconds a month, 0.0126 USD more at 0.0000166667 USD per GB-second (x86,
> eu-west-2, read 2026-12-22). Prod stays at 256 MB.
>
> Finding outside the rule: the mean Billed Duration fell by 560.7 ms for a cold call
> and by 17.1 ms for a warm call at 512 MB. The cold gain comes after the init phase.
> The rule is not changed after the result. Using this finding needs a new change with
> its own rule, set before a new measurement.

The text holds aggregate figures only: no function name, ARN, account id, request id
or trace id.

### D5. The spec delta

One MODIFIED requirement, title unchanged, with the text of 3cc1869 (415 characters,
one line). The scenario "Function configuration matches the inventory" has its THEN
line of 3cc1869 back, with memory 256, and the other four scenarios are copied
unchanged. The trace tags of the existing example still hold.

### D6. The rollout, after this change is archived

Not tasks: they happen after the archive.

1. **Expected plan on the pull request.** Stage shows one in-place update of
   `module.api.aws_lambda_function.this`, changing `memory_size` only
   (`plan-check: import 0, add 0, change 1, destroy 0`). Prod shows an empty plan. Both
   end with `policy: pass`. If either plan holds anything else, the pull request is
   not merged.
2. **The merge starts `apply.yml`.** Stage applies. The prod job then waits for its
   environment approval and, once approved, applies nothing (the empty-plan notice).
3. **No release tag is cut until this change is merged and applied.** A tag cut at 0b31991 has a
   root whose `stage.tfvars` says 512, so once stage is back at 256 its stage plan
   would put 512 back. `bin/tf-plan-check --release` does not refuse that: release
   mode passes any update of the function that does not touch `role`. This tool is not
   changed here. New tags must come from a commit that holds this merge.
4. **Issue #73 is closed by the user after the apply.**

## Risks / Trade-offs

- [A release tag from 0b31991 puts 512 back] Mitigation: the rule of D6.3, and a look
  at the "Plan gate (stage)" summary of any release for `memory_size`.
- [The pull request plan holds more than the one update] It is not merged (D6.1).
- [The apply fails] Nothing else is applied; stage stays at 512. The stage CD role
  already allows the update, and `apply.yml` has run for #117.

## Security considerations

Reviewed against the artifacts, `infra/terraform/shared/policies/cd-deploy-stage.json`,
the diff of commit 0b31991 against 3cc1869, `bin/tf-plan-check`, ADR 0003 and the
checks in tasks.md. Each finding says what it is, what the change does about it, and
which task builds it. A finding with no task is a rule for after the archive, or is
accepted.

### S1. Permissions: nothing widens (task 3.1)

The stage CD role already holds `lambda:UpdateFunctionConfiguration` on the stage
function's ARN, and the statements `KmsForLambda` and `KmsGrantForLambda`, and
`apply.yml` has applied the same kind of update for #117. `infra/terraform/shared`
is not touched, and no `*` is added to an Action or a Resource. The update is one
in-place change of one resource, so a failure leaves stage at 512 and applies
nothing else.

### S2. The ADR is public (task 3.2)

The repository is public and ADR 0003 is read by anyone. The new text holds
aggregate figures only: no function name, ARN, account id, request id or trace id,
and the run times are UTC times of a load test, not of a person. Task 3.2 searches
the added lines for them. The search must not fail on correct text: the ADR says
"Figures come from the Lambda REPORT lines", so the word `REPORT` alone is allowed
prose. The task looks for a raw REPORT line instead (a line that starts with
`REPORT `, or any `RequestId` or `TraceId`), and for the function-name pattern
`greeter-http-(stage|prod)-Greeter`.

### S3. A restore from an old commit must not revert someone else's change (tasks 1.1, 2.2, 3.5)

`git restore --source=3cc1869` replaces whole files. It is exact only if nothing but
#117 changed those files since 3cc1869. At the time of this review that holds: `main`
is at 0b31991, and #117 is the only change to those files since 3cc1869.
If another pull request lands on `main` first and touches `main.tf`,
`variables.tf`, the test file or the ADR, a blind restore would silently undo it,
and an infrastructure or security fix could be lost in a "return to 256" change.
The change does three things about it. Before any restore (1.1, and again in 2.2),
`git diff --stat 0b31991 main -- infra/terraform/greeter-http docs/adr` must be empty,
and if it is not, the agent stops and tells the user, who decides whether to reverse
only the hunks of #117 instead. After the restore, task 3.5 checks that the diff
against `main` of `main.tf`, `variables.tf` and the test file is exactly the reverse of
the diff 0b31991 made against 3cc1869, so the restore reverts #117 and nothing else.

### S4. Downsizing is safe for memory (no task, accepted)

Max Memory Used was 129 MB at both sizes, so 256 MB leaves 127 MB of headroom, about
half. Stage ran at 256 MB before #117, and prod runs the same code at 256 MB now. An
out-of-memory failure would show as 5xx responses and the stage alarms, and the
rollback is a new pull request. The headroom is measured under a controlled load, not
under every possible request. That is accepted: in the five days before the baseline,
stage used at most 130 MB over 7,752 calls at 256 MB.

### S5. A release tag from an older commit undoes this change, and tags are permanent (rule, no task)

This is an integrity finding, and it has a worse edge than in #117. A tag cut at
0b31991 has a root whose `stage.tfvars` says 512, and `bin/tf-plan-check --release`
passes a function update that does not touch `role`, so once stage is at 256 such a
release would put 512 back, with only `update memory_size` in the job summary to show
it. Release immutability is on, so a wrong tag and its release can never be moved or
replaced, only superseded by a new patch tag. The rule is: no tag until this change is
merged and applied, and before any later tag, `git merge-base --is-ancestor <merge
commit of this change> <commit to tag>` must exit 0. The tool is not changed here.

### S6. The figures come from the user's measurement (task 2.3)

The ADR will state numbers that the repository cannot recompute: the REPORT lines were
read from AWS by the user. The user recomputed the differences and monthly totals from
the saved lines before this proposal was committed, so task 2.3 copies the text of D4
as it stands. The raw measurement output stays under `tmp/`, which
`.gitignore` excludes, and is never pasted into the repository or issue #73; the user
keeps it until the pull request is merged and then deletes it.

### S7. Prod stays isolated, and the test gets stricter (tasks 1.1, 3.3)

`prod.tfvars` is untouched. The restored assertion requires 256 and equality with the
inventory for both environments, so stage can no longer differ from the inventory
without a failing test, and a stray 512 in prod fails it as before. The plan for prod
must be empty (D6.1), and the digest check at the merge makes approving the prod job
safe: a plan that is not the reviewed one applies nothing.

### S8. The lock file stays untouched (task 3.4)

A bare `terraform init` can rewrite `.terraform.lock.hcl`, which fails the plan checks
and stops `apply.yml` at its tree step. Every `init` in the tasks uses
`-backend=false -lockfile=readonly -input=false`, and task 3.4 checks the diff.

### S9. Cost and exposure (informational)

The stage API is public (no authorizer, no API key) and bounded by the route throttle
of 25 requests a second. Returning to 256 MB halves the memory price of every
millisecond there, so the worst case falls. The throttle, the timeout and every other
input stay as they are, and task 3.3 checks the `stage.tfvars` diff for that.

### S10. The agent's reach

The agent runs nothing that reaches AWS. It runs `terraform fmt`,
`init -backend=false -lockfile=readonly -input=false`, `validate` and `test`, and the
repository's own checks. No email address, secret or token goes into any file.

## Open Questions

None. The proposal asked why 21.3 ms and 2141 GB-seconds differ in the last digit from
a recomputation of the rounded values. They are computed from the unrounded means of the
saved REPORT lines, and D1 and the ADR text say so.
