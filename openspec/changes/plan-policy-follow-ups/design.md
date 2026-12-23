# Design

## Context

See proposal.md for why. Observed in the repository at `fd3ecfb`:

- `policy/plan/iam.rego` holds three rules. `iam-wildcard-resource` reads five
  carriers (`aws_iam_policy`, `aws_iam_role_policy`, `aws_iam_user_policy`,
  `aws_iam_group_policy` and each `inline_policy` of `aws_iam_role`) through
  `documents` and `statement_pairs`, counts a statement as an Allow unless its
  `Effect` is exactly `"Deny"` (`allows`), and uses the `allowlist` of five
  actions. A message is `plan.message(id, rc)`: the rule id and the printable
  address, nothing else.
- `plan.yml` installs conftest with `bin/install-conftest` from the base
  checkout before the AWS credentials step, plans with `-out`, runs
  `terraform show -json`, and checks the JSON with
  `env -i PATH=/usr/bin:/bin HOME=<dir> XDG_DATA_HOME=<dir> $RUNNER_TEMP/conftest/conftest test --policy <workspace>/policy/plan --output json`.
  It keeps a message only when it is at most 300 printable ASCII characters
  shaped `<rule-id>: <address>`. `plan.yml` does not change.
- `drift.yml` plans the applied release's root (checked out into `release/`)
  with `-detailed-exitcode`, writes stdout and stderr to `tmp/drift-<env>.txt`,
  and has a deletion protection step with
  `if: ${{ !cancelled() && steps.outputs.outcome == 'success' }}`.
- `greeter-infra-modules` at the pinned commit
  `2ea83eaebbbd528d61875803761bb2b8db5983e8` builds three identity policies this
  root plans: the function's `data` and `tracing` policies and the canary policy
  (`modules/lambda-http-api/main.tf`, `modules/observability/main.tf`). Its
  canary log group ARN is
  `arn:aws:logs:<region>:<account>:log-group:/aws/lambda/cwsyn-*`, and its bucket
  ARN is `arn:aws:s3:::<bucket>`.

## Goals / Non-Goals

**Goals:**

- Deny a broad Resource without a false denial for the function policy and the
  canary policy of the pinned modules.
- Run the same policies on the plan of the applied release every night.

**Non-Goals:**

- Anything the proposal lists as a non-goal.
- A policy for `Principal`, `Condition`, trust policies or resource policies.
- Removing the plan file or the plan JSON from the runner at the end of the job.
  The runner is discarded and no step uploads `tmp/` (S1).

## What this adds

The pull request check and the nightly check read the same rules, but not the
same plan.

- A value that is unknown on the pull request is known in the nightly plan.
  The pull request plan is made before the apply, so a policy that names an ARN
  that is not created yet has no known `policy` and passes (`A rule denies only
  a known value`). The nightly plan is made against the state of the applied
  release, where those ARNs exist, so the same policy is known and is judged.
- A drifted value is reported by the plan itself. The `after` value of a plan
  is the configured one, and conftest reads only `after`, so the policy check
  never sees the live value. When the live value differs, the plan exits 2 and
  the existing drift report names the resource. The policy check answers only
  whether the configuration is acceptable.

## Decisions

### D1. The rule `iam-broad-resource`

It is added to `policy/plan/iam.rego` after `iam-wildcard-resource`, and reads
`statement_pairs` and `allows` as that rule does. A statement is denied when
some Resource string is broad and some Action is a string whose lower-case form
is not in `allowlist`. A Resource or Action that is not a string, a missing
`Action` (a statement with `NotAction`) and a missing `Resource` give no denial.
`plan.message` gives the message, and the set of messages gives one message per
resource however many statements or ARNs are broad.

A wildcard is `*` or `?`. Split the string on `:`. A Resource is broad when:

- (a) it is not exactly `*`, it holds a wildcard and has fewer than six parts;
- (b) its third part (the service) holds a wildcard;
- (c) the service is `s3`, `sns`, `sqs` or `execute-api`, and the text from the
  sixth part on (the parts from the sixth on, joined with `:`) starts with a
  wildcard;
- (d) the service is any other one, and the text from the sixth part on, after
  one optional leading `/`, has a wildcard in its first segment (up to the
  first `:` or `/`), or has a wildcard right after that segment and its
  separator, with one more optional `/` between.

A sketch that was run in a scratch copy with conftest 0.71.1 (not in the
repository). It gave the expected result for every example in the specs: the
18 broad examples denied, the 11 named examples passed, the five allowlisted
actions on a broad Resource passed, and a three-ARN list gave one message.

```rego
specific_services := {"s3", "sns", "sqs", "execute-api"}

has_wildcard(text) if regex.match(`[*?]`, text)

broad_resource(resource) if {            # (a)
	resource != "*"
	has_wildcard(resource)
	count(split(resource, ":")) < 6
}

broad_resource(resource) if {            # (b)
	has_wildcard(split(resource, ":")[2])
}

broad_resource(resource) if {            # (c)
	parts := split(resource, ":")
	count(parts) >= 6
	parts[2] in specific_services
	regex.match(`^[*?]`, concat(":", array.slice(parts, 5, count(parts))))
}

broad_resource(resource) if {            # (d), first segment
	parts := split(resource, ":")
	count(parts) >= 6
	not parts[2] in specific_services
	tail := trim_prefix(concat(":", array.slice(parts, 5, count(parts))), "/")
	regex.match(`^[^:/]*[*?]`, tail)
}

broad_resource(resource) if {            # (d), after the separator
	parts := split(resource, ":")
	count(parts) >= 6
	not parts[2] in specific_services
	tail := trim_prefix(concat(":", array.slice(parts, 5, count(parts))), "/")
	regex.match(`^[^:/]*[:/]/?[*?]`, tail)
}
```

The helper names must not collide with a name in another file of `package
main`; `conftest verify` shows a clash.

Alternative considered: one regular expression on the whole ARN. Rejected: the
four shapes differ by service and are easier to test and to read as separate
rules, and the s3, sns, sqs and execute-api case needs the text from the sixth
part on, which the other services treat as `type/name`.

The pass list follows from the shapes: `arn:aws:s3:::greeter-*` (the wildcard
is not at the start), `arn:aws:logs:...:log-group:/aws/lambda/cwsyn-*` (the
wildcard is in the name, not the first segment), `table/example/index/*` and
`/apis/abc123/*` (the wildcard is two segments in) and
`arn:aws:sns:...:topic:*` (a topic name is not a path, and the service is in
the list in (c)).

The allowlist does not change, so `xray:PutSpans` on `arn:*` passes this rule.
That is the decided scope: this rule adds a case to `iam-wildcard-resource`; it
does not narrow the allowlist (S7).

### D2. The count of rules

The count becomes ten in the two specs, in `RULE_IDS` and `every_rule_broken`
of `spec/support/policy_plan.rb` (the second adds a statement with a broad
Resource to its broken policy), in the titles and comments of the specs that
say nine, and in the first paragraph of the runbook section. The runbook gets
one bullet for `iam-broad-resource`: name the service and the resource in the
statement, or, when the action takes no resource type, ask in a policy pull
request for the allowlist to grow.

### D3. `drift.yml`: install, plan file, policy step

- **Install.** A step `Install conftest` runs `bin/install-conftest`, with no
  `working-directory` and no `env`, directly after the `setup-terraform`
  step. That is before the step that checks `AWS_DRIFT_ROLE_ARN` and before the
  credentials step, so no credential exists while it downloads, and the step
  that precedes the credentials step is still the role check (the existing
  scenario "A missing drift role ARN fails before credentials" says "the step
  before the credentials step", so it stays true). The main checkout is the
  workspace root. `release/` is checked out later and never supplies a tool or
  a policy.
- **Plan.** The plan command gets
  `-out="${GITHUB_WORKSPACE}/tmp/drift-${ENVIRONMENT}.tfplan"`. After the
  command, and before the `case`, the step writes `planned=true` to
  `$GITHUB_OUTPUT` when `code` is 0 or 2. The `case` that prints the summary
  and exits is not changed. This relies on the runner keeping the outputs a
  step wrote before it failed, as the gate step of `plan.yml` already does with
  `report`. The manual run after the merge does not show it when there is no
  drift; the first run that finds drift does.
- **Policy step.** `Check the drift plan against the policies`, with
  `if: ${{ !cancelled() && steps.plan.outputs.planned == 'true' }}`, `env`
  holding only `ENVIRONMENT`, `shell: bash`, and no `continue-on-error`. The
  shell is named because `drift.yml` has no default: without it GitHub runs
  bash without `pipefail`, and the sealed tests run it with `pipefail`. It
  1. runs `terraform -chdir=release/infra/terraform/greeter-http show -json
     "${GITHUB_WORKSPACE}/tmp/drift-${ENVIRONMENT}.tfplan"` with stdout to
     `tmp/drift-<env>.json` and stderr appended to `tmp/drift-<env>.txt`;
  2. when `show` exited 0, runs conftest as `plan.yml` does: `env -i PATH=/usr/bin:/bin HOME=<dir> XDG_DATA_HOME=<dir>`
     and `${RUNNER_TEMP}/conftest/conftest test --policy "${GITHUB_WORKSPACE}/policy/plan" --output json "<plan json>"`,
     `<dir>` from `mktemp -d` and removed after the call, stdout to
     `tmp/drift-<env>-policy.json` and stderr to `tmp/drift-<env>-policy.err`;
  3. gives `policy: pass` for exit 0, the sorted unique accepted messages
     prefixed with `policy: ` for exit 1 with at least one, and `policy: error`
     for everything else, with the same `jq` filter as `plan.yml` (a string of
     at most 300 characters that matches `\A[a-z][a-z0-9-]*: [ -~]+\z`);
  4. appends the lines to `$GITHUB_STEP_SUMMARY` in a `text` fence with more
     backticks than the longest run inside it (the `fence_for` function of the
     gate step in `plan.yml`);
  5. prints nothing, except on a denial or an error the one line
     `::error::the policy check of the drift plan of ${ENVIRONMENT} failed; the job summary says why`,
     and exits 1.

  The summary gets no heading: it is the summary of the job `Drift (<env>)`.
  The step name, the output file names and the wording of the `::error::` line
  are choices of this design; the specs fix them so the tests can.

- **The protection step** keeps its `if`. `!cancelled()` runs it after a failed
  policy step, and it does not run when the outputs step did not succeed.

Alternative considered: run conftest in the plan step. Rejected: the plan step
must keep its exit codes, log and summary, and the policy step must run after
exit 2, which a second command in the same step cannot do after `exit 1`.

### D4. Tests

All tests are red first (task group 1) and need the test guard opened by the
user. The drift tests extend `spec/workflows/drift_workflow_spec.rb` with a
sealed runner for the policy step, built as the existing `run_step` and as
`spec/support/policy_step_runner.rb` build theirs: `HOME`, workspace and
`RUNNER_TEMP` are separate temporary directories, `PATH` is a decoy directory
and then `/usr/bin:/bin`, and the existing stub
`spec/fixtures/policy_step/bin/conftest` is copied to
`$RUNNER_TEMP/conftest/conftest`. That stub and that runner are not edited.
`spec/fixtures/drift/bin/terraform` learns `plan -out=<file>` (it creates the
file) and `show -json <file>` (it prints `FAKE_SHOW_OUT` on stdout and
`FAKE_SHOW_ERR` on stderr and exits `FAKE_SHOW_EXIT`, default 0).

### D5. The runbook

Under "When drift is reported" a new bullet names the step, the three forms of
the line, and says: the policies come from `main` and the configuration from
the applied release, so a stricter policy can fail the nightly run before the
next release, which is intended. What to do: read the summary, look up the fix
of the rule id in "Policy on pull request", fix the configuration through a
pull request and the normal apply or release, and never apply locally. For
`policy: error` it says to run `drift.yml` again by hand once and to tell the
maintainer when it repeats; that sentence is copied from the section "Policy
on pull request" and was accepted in the proposal review.

## Security review

Walked as `.kiro/steering/security-review.md` asks: findings as a table before
any change. The handler items of that checklist (OWASP API Top 10 for the
handler, dependency confusion on greeter-core) do not apply; this change has no
handler code. The Wave 1 additions apply as far as they name tooling: no new
traffic to a deployed stage, no new token or secret, no new third-party action
(`bin/check-action-pins` runs in the last group), and no event payload.

| # | Finding | Decision | Test |
|---|---------|----------|------|
| S1 | The new plan file and plan JSON hold plan values, and the repository is public. A value could reach the log, the summary or an artifact. | The plan file, `show` stdout, `show` stderr, conftest stdout and conftest stderr go only to files under `tmp/` on the runner. The policy step prints nothing but one fixed line and writes only `policy:` lines to the summary. `jq` errors go to `/dev/null`. No step uploads an artifact or a cache. The runner is discarded, so the files are not removed. | Scenario "No plan value reaches the log, the summary or an artifact" (marker on every stream of `terraform show` and conftest; no `actions/upload-artifact` or `actions/cache` step). Existing scenario "No plan value reaches the log or the summary" for the plan step, whose log and summary do not change. |
| S2 | Policies or conftest taken from `release/` instead of `main`. The release is an older commit, so its policies could be weaker or its `bin/install-conftest` could differ. | `bin/install-conftest` runs from the workspace root with no `working-directory`. The policy path is `${GITHUB_WORKSPACE}/policy/plan`. The only use of `release/` in the new step is the `-chdir` of `terraform show`. | Scenarios "Conftest is installed from main before the credentials" and "Conftest runs by its path, with the policies of main and a bare environment" (a `release/policy/plan` in the workspace is not the path conftest gets). |
| S3 | A decoy `conftest` (or `jq`) on `PATH`. `bin/install-conftest` appends `$RUNNER_TEMP/conftest` to `GITHUB_PATH`, and an earlier step could put another file first. | Conftest is called by `${RUNNER_TEMP}/conftest/conftest` under `env -i` with `PATH=/usr/bin:/bin`, and `jq` as `/usr/bin/jq`, as `plan.yml` does. `terraform show` uses the `terraform` of `setup-terraform` on `PATH`, as the plan step does; that is accepted because both run the same binary with the same credentials. | Scenario "Conftest runs by its path, with the policies of main and a bare environment" (decoy first on `PATH`; it never runs). |
| S4 | The AWS credentials of the credentials step reach conftest through the environment. The OIDC step exports them to every later step. | conftest runs under `env -i` with only `PATH`, `HOME` and `XDG_DATA_HOME`, the last two a new empty directory that is removed. The step's own `env` holds only `ENVIRONMENT`. | Same scenario (the stub's environment has exactly three variables, and none of `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `GITHUB_TOKEN`); the sealed runner of the drift spec already fails when a step's own `env` sets `AWS_`, `GH_` or `GITHUB_TOKEN`. |
| S5 | A workflow command or Markdown in a resource address. An address can hold `::error::`, a newline or a run of backticks. | `plan.message` replaces each character outside printable ASCII with `?`. The step keeps a message only when it is at most 300 printable ASCII characters shaped `<rule-id>: <address>`, so `::error::forged` and a message with a newline are dropped. The log never receives a message. The summary fence has more backticks than the longest run inside it. | Scenarios "A denial fails the job and is listed without values" and "A backtick run in an address does not close the summary fence". The existing plan step's grep of addresses into its own fence is not changed by this change; it is a known gap outside the scope (see Risks). |
| S6 | A failure reported as a pass. | `policy: pass` is written only when `show` exited 0 and conftest exited 0. A failed `show`, a missing conftest, an exit code other than 0 and 1, and exit 1 with no usable message all give `policy: error` and fail the job. The plan step writes `planned=true` on exit 0 and 2, so the policy step is not skipped after a clean plan, and its `if` is exact. No step has `continue-on-error`. | Scenarios "An error fails the job and is summarised as policy error", "The policy step runs after drift and only when a plan was written", "A finished plan is marked as planned". |
| S7 | Ways to write a broad ARN that the rule misses. | Accepted limits, each stated: a wildcard only in the partition, region or account of a named resource (`arn:aws:dynamodb:*:*:table/example`); a wildcard in a name that is not its start (`arn:aws:s3:::greeter-*`, `table/example*`, `cwsyn-*`), which the modules use; a broad Resource with only allowlisted actions (`xray:PutSpans` on `arn:*`), because the allowlist does not change; a statement with `NotAction` and no `Action`, which `iam-not-action-or-resource` denies; policies outside the five carriers, unknown policies, and non-JSON policies; a wildcard in a `Condition` or a `Principal`. A service name in other letter case falls to shape (d), which still denies a wildcard at the start. | Scenarios "A wildcard only in the partition, region or account of a named resource passes", "A named Resource passes", "Only an action off the allowlist makes a broad Resource a denial" and "Only a known document is judged". |
| S8 | A false denial that blocks every pull request. The rule is on `main` after the merge, so the plan checks of every later pull request that plans apply it, and a plan error (a rule that raises) would give `policy: error` on all of them. | The scenario "The policies of the pinned modules pass" feeds the function and the canary policy of the pinned modules to the rule. A value of the wrong type gives no denial and no error. A pull request that changes only `policy/` runs no plan, so a false denial is repaired by a pull request that is not blocked by it, and `conftest verify` in the `Terraform` job and `bin/tf-check` run the unit tests of the rule. No plan is run against AWS from here, so the real plans are first judged by the manual `drift.yml` run after the merge. | Scenarios "The policies of the pinned modules pass" and "Only a known document is judged"; `iam_test.rego`. |
| S9 | The nightly job fails because `main` has a stricter policy than the applied release, or a false denial. There is no label override. | Intended, and said in the runbook with what to do: fix the configuration through a pull request and the normal apply or release, never apply locally. A false denial is repaired by a policy pull request (S8). | Scenarios "The subsection says why a run can fail before a release" and "The subsection says what to do about a policy line". |
| S10 | `bin/install-conftest` downloads from GitHub in the nightly job. | It checks a pinned SHA-256 before it unpacks, fails with a fixed `::error::` line, and runs before the credentials step, so a failed download costs no AWS call. A failed download fails that night's run and the next run tries again. | Existing `bin/install-conftest` scenarios; "Conftest is installed from main before the credentials". |

## Risks / Trade-offs

- [The real plan of stage or prod holds a statement the rule denies, which no
  test here shows, because no plan is run against AWS from this work] → The
  pinned modules' statements are tested (S8). The manual `drift.yml` run
  after the merge shows it before any pull request is blocked, and a policy-only
  pull request repairs it.
- [`planned=true` is lost when a step fails, so the policy step is skipped
  after drift] → The step writes the output before it exits, as the gate
  step of `plan.yml` does. The sealed test shows only that the line is written.
  The first run that finds drift shows the whole path on GitHub. If the policy
  step is skipped there, the job still fails because of the drift.
- [The summary of the existing plan step puts addresses from the plan text in a
  fence of three backticks, so an address with a backtick run could break out of
  it] → Not changed here: the prompt keeps that step's summary as it is. Report
  it as a follow-up.
- [An empty or missing `policy/plan` makes conftest exit with an error or pass
  with no rule] → The policies come from the main checkout, and `conftest
  verify` in `bin/tf-check` and in CI checks them on every pull request.
  `plan.yml` has the same property.
- [A stricter policy fails the nightly run before the next release] →
  Intended (S9).

## Open Questions

None.
