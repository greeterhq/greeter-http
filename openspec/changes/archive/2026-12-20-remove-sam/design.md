# Design

## Context

See proposal.md for why. Facts this design depends on, all read from the repo
at `3ed5573` (main, after #104) without AWS:

- **What still matches SAM tooling.** `git grep -i` for `sam deploy`,
  `sam build`, `sam local`, `aws-actions/setup-sam`, `CloudFormation`,
  `describe-stacks` and `infra/template.yaml`, outside `docs/adr/`,
  `openspec/`, `infra/terraform/inventory/`, `CHANGELOG*` and
  `docs/runbooks/adopt-terraform.md`, matches 21 files:
  - deleted by this change: `infra/template.yaml`, `infra/rollback.sh` and
    `spec/infra/template_retention_spec.rb`;
  - changed in behaviour: `bin/security-scan` (cfn-lint), `bin/check-action-pins`
    and its spec and fixture (setup-sam), `perf/cloudwatch_init_duration.rb`
    (`aws cloudformation describe-stack-resources`);
  - comments and docs: `.github/workflows/cd.yml` (2 lines), `ci.yml`,
    `slo-report.yml`, `.gitignore`, `lib/greeter_http/app.rb` (2 comments),
    `lambda_function.rb`, `infra/terraform/shared/policies/README.md`,
    `spec/infra/terraform_imports_spec.rb`, `README.md` (13 lines) and
    `docs/observability.md` (2 lines);
  - kept on purpose: `.talismanrc:310` (`- filename: infra/template.yaml`), and
    the specs that test for absence, `spec/workflows/cd_terraform_deploy_spec.rb`
    and `spec/workflows/ci_release_zip_spec.rb`.
- **No workflow uses SAM.** No step uses `aws-actions/setup-sam` (issue #71
  already removed it from the workflows), and no `run` calls `sam`. The only
  setup-sam references left are `MAJOR_ONLY` in `bin/check-action-pins`, its
  fixture `spec/fixtures/action_pins/major_only.yml`, the example that reads
  it, and `README.md`.
- **cfn-lint** is installed by the security job's step "Install IaC scanners
  (cfn-lint, checkov)" (`pipx install cfn-lint checkov`) and run by
  `bin/security-scan` on `infra/template.yaml`. Under `STRICT=1` a missing
  scanner is a failure, so the template cannot be deleted without removing
  cfn-lint. checkov runs on `infra/` and stays.
- **The only test that reads `infra/template.yaml`** is
  `spec/infra/template_retention_spec.rb`, for stack-retention "Every template
  resource is retained", the capability's only requirement.
- **`perf/cloudwatch_init_duration.rb`** defaults `STACK` to `sam-app`, asks
  `aws cloudformation describe-stack-resources` for the physical id of
  `GreeterFunction`, and reads `Init Duration` from `/aws/lambda/<name>`. The
  root has the output `function_name`. `bin/cold-start-gate` reads the report's
  `cold starts` and `init mean` lines, which do not change.
- **`.aws-sam`.** `bin/package-lambda` unpacks an old release's tarball,
  including its `.aws-sam/build/GreeterFunction/`, in a `Dir.mktmpdir`, so
  nothing writes `.aws-sam/` in the repo. The `.gitignore` entries `/env.json`
  and `/samconfig.toml` guard files that held personal local settings.
- **ADR 0004** already has the status `Accepted (2026-12-17)`.
- **Stack-name variables.** No workflow reads `STAGE_STACK_NAME`
  (`spec/workflows/cd_terraform_deploy_spec.rb` checks every CD job).
  `slo-report.yml` passes `PROD_STACK_NAME` to `bin/slo-report` as
  `SLO_STACK_NAME`.
- **OpenSpec 1.14.1** refuses a MODIFIED block that drops a scenario, so the
  pin requirement is REMOVED and ADDED; and refuses to archive a change that
  removes a capability's last requirement unless `.openspec.yaml` sets
  `retire_capabilities: true`.
- **The trace check** exempts a requirement an active change lists under
  REMOVED, and knows the headings of ADDED and MODIFIED sections.

## Goals / Non-Goals

**Goals:**
- No SAM tool, file, exception or instruction is left outside the paths that
  record history, and a spec keeps it that way.
- Nothing that runs today changes behaviour, except that cfn-lint no longer
  runs, the pin check has no exception, and the perf script needs the function
  name.

**Non-Goals:**
- Editing the excluded paths (D7) or `.talismanrc` (D5).
- Any change to infrastructure or to the service.

## Decisions

### D1. The SAM-mention check is one spec file

`spec/tooling/sam_tooling_mentions_spec.rb` holds the check as a small module
defined in the file, `SamToolingMentions.call(root:)`, and the four examples of
"No tracked file mentions SAM tooling". Keeping the check in the spec file
keeps the allowlist to files that test for absence. The module:

- lists files with `git -C <root> ls-files -s -z`, so only tracked files
  count, and skips a tracked symlink (mode `120000`, Security considerations
  S2), a listed file that is missing from the working tree, and a file that
  holds a NUL byte (binary);
- matches each line against one case-insensitive pattern built from the seven
  strings in the requirement;
- skips the excluded paths and the allowlist below, each with a one-line reason
  in a constant;
- returns `"<path>:<line>: <text>"` per match. The repository example fails
  with all of them in its message.

Excluded paths:

| Path | Reason |
| --- | --- |
| `docs/adr/` | Accepted decisions, kept as written. |
| `openspec/` | Specs and archived changes record the cutover; main-spec text changes only at archive. |
| `infra/terraform/inventory/` | Recorded live values, including the `aws:cloudformation:*` tags. |
| `CHANGELOG*` | Release history (no such file today). |
| `docs/runbooks/adopt-terraform.md` | The cutover record. |
| `.talismanrc` | Talisman checksum list, maintained by the user. |

Allowlisted spec files:

| File | Reason |
| --- | --- |
| `spec/tooling/sam_tooling_mentions_spec.rb` | The check itself holds the patterns. |
| `spec/workflows/cd_terraform_deploy_spec.rb` | Tests that no CD job uses setup-sam, `aws cloudformation` or SAM. |
| `spec/workflows/ci_release_zip_spec.rb` | Tests that the release job uses no setup-sam. |
| `spec/perf/cloudwatch_init_duration_spec.rb` | Tests that the perf script makes no CloudFormation call. |
| `spec/docs/remove_sam_docs_spec.rb` | Tests that the docs no longer name SAM, CloudFormation or the template. |

The three fixture scenarios run the module on a temporary git repository
(`git init`, files written and `git add`ed, no commit), so no fixture file in
the repo holds a pattern. Those three pass as soon as the module is written;
the repository example is the red one, and lists today's mentions in
`README.md`, the workflows and the other files in Context.

Alternatives: a `bin/` script run by CI (one more tool, and the trace format
already runs specs); a pattern list without the allowlist (the absence specs
would have to stop naming what they test).

### D2. cfn-lint goes, checkov stays

The security job installs only checkov, pinned to the Terraform job's version
(`pipx install checkov==3.4.14 || pip install --user checkov==3.4.14`, Security
considerations S1), its scan step is named for bundle-audit and checkov, and
`bin/security-scan` loses its cfn-lint section and the `TEMPLATE` variable.
`STRICT=1` still fails on a missing scanner, now bundle-audit or checkov. The
two MODIFIED dependency-scanning requirements describe that, and the Security
Test scenario checks that neither the job nor the script names cfn-lint.

### D3. The pin check has no exception

`MAJOR_ONLY`, `MAJOR_COMMENT` and the exception comment go from
`bin/check-action-pins`, so a `# v2` comment is "SHA has no exact vX.Y.Z tag
comment" for every action. The new fixture
`spec/fixtures/action_pins/major_tag_comment.yml` uses `actions/setup-go` with
`# v5`, not setup-sam, because the SAM-mention check scans fixtures. A fixture
cannot show the exception is gone (no action is in the list any more), so the
example also checks that the script defines no `MAJOR_ONLY`. The five tests of
the kept scenarios are retagged with the ADDED requirement's slug.

### D4. The perf script needs the function name

`perf/cloudwatch_init_duration.rb [FUNCTION_NAME]`:

- with an argument, that is the function;
- without one, it runs
  `terraform -chdir=infra/terraform/greeter-http output -raw function_name` as
  an argument array and takes its output; that reads the state of whichever
  backend the user initialised the root with, so the environment is the user's
  choice and the command is the user's to run (it reaches the S3 state);
- if neither gives a name, or the name is not 1 to 64 letters, digits, `-` or
  `_` (Lambda's rule), it prints a usage line naming both ways and exits 2
  before any `aws` call.

No `STACK` variable, no `sam-app` default and no `aws cloudformation` call
remain. `AWS_REGION`, `AWS_PROFILE` and `WINDOW_MINUTES` keep their defaults,
and the report lines `bin/cold-start-gate` reads are unchanged. Its spec runs
the script with stub `aws` and `terraform` first on `PATH`; it carries no
requirement tag, because no OpenSpec scenario describes the script.

### D5. `.talismanrc`

The check skips `.talismanrc`. The user removes its stale entries for
`infra/template.yaml` and `env.json.example` in the implementation commit.

### D6. Stack-name variables

`PROD_STACK_NAME` stays: `slo-report.yml` passes it to `bin/slo-report` as
`SLO_STACK_NAME`, the `Stack` dimension of the request metrics, which is the
stack name `greeter-http-prod` the function still emits as
`GREETER_STACK_NAME`. `STAGE_STACK_NAME` is read by nothing; the user deletes
it with `gh variable delete STAGE_STACK_NAME --repo greeterhq/greeter-http`
("Remove SAM", step 2).

### D7. Excluded paths that still name the template

The Purpose of `openspec/specs/slo-definitions/spec.md` still names the
CloudFormation template, and `docs/adr/0003-telemetry-port-and-backends.md`
(and ADR 0004) name `infra/template.yaml` and `bin/iam-check`. They are in
excluded paths and stay as written: an ADR records a decision as made, and a
Purpose edit is a main-spec change outside this change's deltas.

### D8. stack-retention is retired

"Every template resource is retained" is stack-retention's only requirement,
so `.openspec.yaml` sets `retire_capabilities: true`, and archive deletes
`openspec/specs/stack-retention/spec.md`.

### D9. `.gitignore`

`/.aws-sam/` goes (nothing writes it). `/env.json` and `/samconfig.toml` stay
ignored, with comments that no longer name SAM tooling, so a stale local copy
with personal settings is never committed.

### D10. Docs

- `README.md`: no SAM CLI requirement, no "Building" with `sam build`, no
  "Locally with the SAM CLI", no `sam local invoke`, `sam logs` or `sam delete`,
  and no `env.json`. Local development is `bundle exec rackup`, with DynamoDB
  Local through `GREETER_DYNAMODB_ENDPOINT`. Deploying, logs and tear-down point
  at CD and the runbook. The cold-start section shows the new perf usage. No
  word `SAM` is left.
- `docs/observability.md`: `Stack` is the stack name the root sets as
  `GREETER_STACK_NAME`; the canary is the observability module's.
- ADR 0004 is already Accepted; no edit.
- `docs/runbooks/adopt-terraform.md` gets "Remove SAM" (Migration Plan).

### D11. Comments that name SAM tooling

Comment-only edits, no behaviour change: `cd.yml` (2), `ci.yml` (the
`release` line says the job builds the Lambda zip; the security lines name
checkov only), `slo-report.yml`, `lib/greeter_http/app.rb` (DynamoDB Local
instead of `sam local`; the `AWS_SESSION_TOKEN` deletion stays),
`lambda_function.rb` (the gems are vendored by the release job's bundle
install), `infra/terraform/shared/policies/README.md` and
`spec/infra/terraform_imports_spec.rb`.

## Risks / Trade-offs

- [The check flags a legitimate new mention, for example a doc quoting an old
  command] → Put it in an excluded path, or reword; adding to the allowlist
  needs a reviewed spec change.
- [The check reads every tracked file on each run] → A few hundred text files;
  NUL-holding files are skipped.
- [The perf script's terraform fallback reads the remote state] → It is a user
  tool, run with the user's credentials; its spec stubs terraform and aws.
- [A stale local `env.json` or `samconfig.toml`] → Still ignored (D9).
- [Archive deletes `openspec/specs/stack-retention/spec.md`] → On purpose
  (D8); git history keeps it.

## Security considerations

Review against `.kiro/steering/security-review.md`. remove-sam changes no
handler, no IAM policy, no token and no workflow trigger. It deletes SAM files,
removes a scanner and a pin exception, changes a user-run perf script, adds a
spec, and edits comments and docs.

| # | Area | Finding | Severity | Resolution |
| --- | --- | --- | --- | --- |
| S1 | Supply chain | The security job installs checkov with no version (`pipx install cfn-lint checkov`), while the Terraform job pins `checkov==3.4.14`. This change rewrites that install step, so leaving it unpinned keeps a moving third-party package in a job that gates the release. | Low | Code: the install step becomes `pipx install checkov==3.4.14 \|\| pip install --user checkov==3.4.14`, and an untagged example checks that it equals the Terraform job's version (tasks.md 1.3, 2.2). |
| S2 | Information exposure | The SAM-mention check prints each matching line into the CI log. The repo tracks six symlinks under `spec/fixtures/` (`package_lambda/bin/{bundle,gem,sam}`, `tf_check/bin/{checkov,terraform,tflint}`); reading a symlink with `File.read` follows it, so a tracked symlink to a file outside the repo would print that file's lines. | Low | Code: the check skips tracked symlinks (git mode `120000`), and the scenario "Excluded paths are not scanned" covers a tracked symlink whose target has a match (tasks.md 1.1). |
| S3 | IAM scope | No role in this repo can deploy with SAM: no policy in `infra/terraform/shared/policies/` and no file of either root names a `cloudformation:` action. A SAM command kept in an excluded path (for example the runbook's cutover record) cannot run from CI. | None | No code. |
| S4 | Log injection | Every line the check prints starts with the file path, so no matched text can start a GitHub Actions workflow command (`::...`). The lines come from tracked, reviewed files, which Talisman also scans. | None | No code. |
| S5 | Input handling | The perf script's function name comes from the argument or `terraform output`; it is validated against Lambda's naming rule before use, every command is an argument array (no shell), and the terraform exit status is checked (D4). `aws` errors are printed only on the user's terminal. | None | No code beyond D4. |
| S6 | Synthetic traffic | The runbook's version check is one manual malformed `POST /greetings` per API, which writes nothing and sends `X-Greeter-Synthetic: true`, so it stays out of the availability SLI. No tool in the repo gains a prod target. | None | No code. |
| S7 | Scanner coverage | Removing cfn-lint loses nothing: the only CloudFormation file is deleted. checkov still scans `infra/` in the security job, and the Terraform job scans both roots. | None | No code. |
| S8 | Secrets in git | `/env.json` and `/samconfig.toml` stay ignored (D9). If an old local `.aws-sam/` is committed by `git add -A` now that it is not ignored, its built template names CloudFormation resources, so the new check fails the build. | None | No code. |
| S9 | OWASP API Top 10, error leakage, telemetry, tokens, event payloads, greeter-core | Not changed: no handler, `openapi.yaml`, telemetry, token, dispatch payload, `Gemfile` or lockfile change. | N/A | No code. |
| S10 | Test-guard bypass | Group 1 deletes two files under `spec/` and retags five tests; each is tied to a REMOVED requirement in tasks.md, and the trace check still requires a tagged test for every kept or added requirement. | None | No code. |

## Migration Plan

1. The user merges the change (with the `.talismanrc` clean-up, D5). Nothing
   changes in AWS.
2. The user follows "Remove SAM" in `docs/runbooks/adopt-terraform.md`:
   1. merge;
   2. `gh variable delete STAGE_STACK_NAME --repo greeterhq/greeter-http`;
   3. release v0.5.35, whose CD "Plan gate" summary must show
      `import 0, add 0, change 1, destroy 0` with only the Lambda; it also
      carries 3a's SLO inputs, which equal the module defaults;
   4. check `x-greeter-version: 0.5.35` on both APIs, `lt3r6l2x4k` (stage) and
      `dhsuw1brrc` (prod), with a malformed `POST /greetings` that writes nothing
      and sends `X-Greeter-Synthetic: true`.

Rollback: revert the merge; nothing was applied. A bad v0.5.35 is fixed forward
or rolled back as in "Deploy and roll back with Terraform".
