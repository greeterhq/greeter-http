# Design

## Context

See proposal.md for why. Facts this design depends on:

- **How CD starts.** `cd.yml` triggers only on `repository_dispatch` type
  `deploy-release`, sent by the last step of ci.yml's `release` job. GitHub runs
  a `repository_dispatch` workflow on the default branch: `GITHUB_REF` is
  `refs/heads/main` and the workflow file and a checkout with no `ref` are
  main's. The release commit is reached only by SHA (`needs.resolve.outputs.sha`).
  So the `stage` and `prod` environments need only the `main` deployment branch
  policy and no `v*` tag policy. v0.5.32 deployed with main only. The runbook
  step that expected a `v*` tag policy ("Adopt the shared roles" step 1) is
  wrong and is corrected here.
- **The CD roles** (`infra/terraform/shared`, applied): `greeter-http-cd-stage`
  trusts only `environment:stage`, and `greeter-http-cd-deploy` trusts only
  `environment:prod`. Each can read its environment's resources, update its
  function's code and configuration, pass its function role to Lambda, and read
  and write its own state and lock. Neither can call SAM or CloudFormation,
  write any other resource, or call `dynamodb:UpdateTable`.
- **Today's CD** deploys with `sam deploy` from the SAM tarball, reads the API
  URL with `aws cloudformation describe-stacks`, and calls `infra/rollback.sh`
  on a smoke failure. Its jobs read `vars.AWS_DEPLOY_ROLE_ARN`,
  `vars.STAGE_STACK_NAME` and `vars.PROD_STACK_NAME`.
- **The function at runtime** (`infra/terraform/inventory/greeter-http-<env>.json`
  and `lambda_function.rb`): handler `lambda_function.handler`, `x86_64`,
  `ruby3.3`. `lambda_function.rb` adds `vendor/bundle/ruby/3.3.0` to the gem
  path. The ADOT collector reads `/var/task/collector.yaml`
  (`OPENTELEMETRY_COLLECTOR_CONFIG_URI`). Nothing in `lib/`, `lambda_function.rb`
  or `config.ru` reads `openapi.yaml`.
- **Gems.** `Gemfile.lock` lists the platform `x86_64-linux-gnu` and
  precompiled `google-protobuf` and `ffi` for it, so a Bundler install on the
  `ubuntu-latest` x86_64 runner with Ruby 3.3 matches the Lambda runtime.
  `openapi_first` is in `:test`, and `aws-sdk-cloudwatch` is in `:development`.
- **The root** takes the package as `var.lambda_zip` and hashes it with
  `filebase64sha256`. State stores the function's `filename`, so the path is
  part of the plan.
- **`bin/tf-plan-check`** has the adoption mode (the default) and `--shared`.
  Both share the attribute helpers and the rule that no plan value is printed.

## Goals / Non-Goals

**Goals:**
- A release reaches stage and prod with the same zip CI built, by a reviewed
  plan that a gate checked, with no SAM or CloudFormation call.
- A release can never destroy, replace or import a resource, swap the
  function's role, or change the table, except to turn deletion protection on.

**Non-Goals:**
- Letting CD apply any change other than to the function. Release mode fails
  such a change, and the user applies it from main first (D4).
- Drift detection, the drift role and a new shared gate (`detect-drift`).

## Decisions

### D1. A deploy job: tools from main, root from the release

`deploy-stage` and `deploy-prod` run, in this order:

| Step | What |
| --- | --- |
| checkout | main, no `ref`, `persist-credentials: false`: the tools (`bin/package-lambda`, `bin/tf-plan-check`, `bin/smoke`, the `@smoke` features) |
| checkout | `${{ needs.resolve.outputs.sha }}` into `release/`, `persist-credentials: false`: the root at the release commit |
| setup | `ruby/setup-ruby` with the bundle; `hashicorp/setup-terraform` at the SHA and `1.17.3` ci.yml uses, `terraform_wrapper: false` |
| package | `bin/package-lambda "$TAG" "$GITHUB_WORKSPACE/tmp/lambda-release.zip"` with `GH_TOKEN: github.token` |
| credentials | `aws-actions/configure-aws-credentials`, `role-to-assume: ${{ vars.AWS_DEPLOY_ROLE_ARN }}`, `aws-region: ${{ vars.AWS_REGION }}` |
| init | `terraform -chdir=release/infra/terraform/greeter-http init -backend-config=backend/<env>.hcl -lockfile=readonly -input=false` |
| plan | `plan -var-file=<env>.tfvars -var "lambda_zip=$ZIP" -var "release_tag=$TAG" -var "root_ref=$SHA" -out="$GITHUB_WORKSPACE/tmp/<env>.tfplan" -input=false` |
| gate | `show -json` into `tmp/plan-<env>.json`, then `set -o pipefail; bin/tf-plan-check --release tmp/plan-<env>.json \| tee -a "$GITHUB_STEP_SUMMARY"` |
| apply | `apply -input=false "$GITHUB_WORKSPACE/tmp/<env>.tfplan"` |
| smoke | D3 |

Why tools from main: a release commit could otherwise change the gate that
judges its own plan. This matches today's CD, whose checkout has no `ref`, and
the `zap` job, which takes its tools from main on purpose. The root comes from
the release commit, so the infrastructure applied is the one reviewed with
that release.

Why a fixed zip path: state records `filename`, and `detect-drift` will plan
with the same path. On a runner, `$GITHUB_WORKSPACE` is the same on every run.

Every tag, commit and URL reaches the shell through `env:`, never through
`${{ }}` in a `run` body. The "Debug OIDC claims" step of `deploy-stage` is not
carried over: it was a one-off check of the immutable subject, and it printed
token claims to the log. `infra/rollback.sh` is no longer called: it only
handles CloudFormation stacks. A failed prod smoke fails the job, and the
runbook gives the Terraform roll-back.

Alternatives considered:
- `terraform apply` without a saved plan. Rejected: the gate would judge a
  different plan from the one applied.
- Tools from the release commit. Rejected for the reason above.

### D2. The root records what it applied

`infra/terraform/greeter-http` gets two variables, with no default, and an
output of the same name for each:
- `release_tag`, validated as `^v[0-9]+\.[0-9]+\.[0-9]+$`;
- `root_ref`, validated as 40 lowercase hex characters.

With no default, every plan must say which release and which root it applies.
`detect-drift` reads both outputs from state. The six existing Terraform test
files get both values in their `variables` block. A new test file,
`the-root-records-the-release-it-applied.tftest.hcl`, checks the outputs and
both validations. CD can no longer deploy a release older than this change,
because its root has no such variables. That is accepted: the restore path
uses the failed release's root (D5).

### D3. The API URL comes from the Terraform output

After the apply, the smoke step runs
`terraform -chdir=release/infra/terraform/greeter-http output -raw api_endpoint`,
fails unless the value is exactly `https://<api id>.execute-api.eu-west-2.amazonaws.com`
with the API id from `infra/terraform/inventory/greeter-http-<env>.json` in the
main checkout (S4), writes it to `GITHUB_OUTPUT` as
`api_url` (stage only) and to `GREETER_BASE_URL`, and runs `bin/smoke` (and the
`@smoke` features in `deploy-stage` and `deploy-prod`). k6 and ZAP keep reading
`needs.deploy-stage.outputs.api_url` through `env:`. The acceptance gate keeps
its committed configuration. `restore-stage` does the same with its own apply.

### D4. Release mode of `bin/tf-plan-check`

`bin/tf-plan-check --release PLAN_JSON`, a third mode next to adoption and
`--shared`, with the same input checks (exit 2 on unreadable input), the same
summary line `plan-check: import N, add A, change M, destroy D`, the same
`lambda source_code_hash` line, and the same rule that no plan value is printed.

It passes only the changes a CD role can apply, and fails everything else:

| Change | Result |
| --- | --- |
| update of the `aws_lambda_function` whose changed and unknown attributes do not include `role` | pass, listed |
| update of the `aws_dynamodb_table` that is exactly `deletion_protection_enabled` from `false` to `true` | pass, listed (kept for `detect-drift`, whose local apply of deletion protection uses it) |
| update of the `aws_lambda_function` that changes `role` or makes it unknown | fail |
| any other update of the table | fail |
| any `delete`, any replace (`delete` + `create`), any `importing` | fail |
| any create, and any update of another resource (alarms, SNS, logs, API, canary, KMS, IAM) | fail, with the hint `apply from main first (runbook)` |
| no-op, read | ignored |

Each passing change is a stdout line `plan-check: <address>: <action>
<attribute>, ...`. Each failure is a stderr line `<address>: <action>
<attributes>`, as in the other modes, and the creates and other updates end with
`: apply from main first (runbook)`. CD appends stdout to the job summary, so
the reviewer of a prod approval sees what the plan changes.

Why the function's update passes: `lambda:UpdateFunctionCode` and
`lambda:UpdateFunctionConfiguration` are the only writes a CD role has. Why its
role fails: the CD roles may pass only their own function role (adopt-shared-roles
S7), and no release changes it. Why everything else fails: the CD role cannot
apply it, and an apply that fails half-way leaves the function updated and the
rest not. Failing at the gate stops the release before anything is applied. Why
import fails: a release must never adopt a resource. Why the table: it holds
every count and idempotency record. Turning protection on is the one change it
may get. It stays in release mode because `detect-drift` turns protection on
with a local apply from main gated by this mode; CD never applies it, because
it has no `dynamodb:UpdateTable`.

A release that needs any other change goes in two steps, as the runbook says:
the user plans the change from main, gates it (adoption mode where it applies,
otherwise by eye), and applies it. Only then is the release tagged, and its CD
plan has only the function's update.

The mode is a third top-level module, `TfPlanCheckRelease`, with the same
`Style/OneClassPerFile` exception as `TfPlanCheckShared`, so `TfPlanCheck`
stays under the module length limit.

Alternatives considered:
- A deny-list that passes every change except deletes, replaces, imports, a
  role change and table changes, and lists the rest. Rejected: every change it
  passed outside the function would fail at apply with `AccessDenied`, after
  the function had already been updated.
- Exact before and after values per attribute, as in adoption mode. Rejected:
  a release changes the code hash and may change any function setting
  (environment, memory, timeout), so there is no fixed value to check.

### D5. Restore stage

`restore-stage` keeps its conditions, its outputs and its final failing step,
and runs:
1. checkout main for the tools, and the failed release's commit
   (`needs.resolve.outputs.sha`) into `release/`;
2. `bin/last-good-release "$FAILED_TAG"`;
3. `bin/package-lambda "$GOOD_TAG" "$GITHUB_WORKSPACE/tmp/lambda-release.zip"`,
   which takes the zip or, for an older release, the tarball (D6);
4. credentials, then init, plan with `release_tag` the good tag and `root_ref`
   the failed commit, gate, apply, as in D1;
5. smoke (D3) and the existing steps after it.

Steps 2 and 3 can refuse, and both run before AWS credentials exist, so a
refusal deploys nothing. The root stays at the failed release's commit,
because the good release's root may predate `release_tag`. Only the function
code changes back.

### D6. `bin/package-lambda` takes either form

It lists the release's assets with `gh release view <tag> --repo
greeterhq/greeter-http --json assets --jq '.assets[].name'`, an argument array
with no shell:
- with `greeter-http-<tag>.zip` and its `.sha256`, it downloads both, verifies,
  and moves the zip to `OUT_ZIP` unchanged, so `source_code_hash` is the hash
  of the published asset;
- otherwise, with `greeter-http-<tag>.tar.gz` and its `.sha256`, it does what
  it does today;
- with neither, it fails naming both.

It still never builds, and prints the base64 SHA-256 line.

### D7. The release job builds the zip with Bundler

After the steps that need `bundle exec` (the VERSION check and the greeter-core
version), the `release` job:
1. copies `lambda_function.rb`, `lib/`, `collector.yaml`, `Gemfile` and
   `Gemfile.lock` into `dist/function/`;
2. in `dist/function`, sets `bundle config set --local` `deployment true`,
   `without development:test` and `path vendor/bundle`, and runs
   `bundle install`, so the gems land in `vendor/bundle/ruby/3.3.0`. The three
   settings are written to `dist/function/.bundle/config` as `BUNDLE_DEPLOYMENT`,
   `BUNDLE_WITHOUT` and `BUNDLE_PATH`, which stays in the zip;
3. removes `vendor/bundle/ruby/3.3.0/cache` (the downloaded `.gem` files, which
   nothing loads);
4. runs the two test-gem checks (`openapi_first-*`, `aws-sdk-cloudwatch-*`)
   on `dist/function`;
5. zips the contents of `dist/function` into `dist/greeter-http-<tag>.zip`
   (`zip -q -r -X`) and writes its `.sha256` with `sha256sum`;
6. unzips the zip into a new directory and fails unless `lambda_function.rb`,
   `lib/`, `collector.yaml`, `.bundle/config` and `vendor/bundle/ruby/3.3.0`
   exist in it;
7. copies `openapi.yaml` into `dist/` and writes `dist/openapi.yaml.sha256`;
8. publishes the release (D11).

`aws-actions/setup-sam` and `sam build` leave the job. The repo bundle that
`setup-ruby` installed is not touched, because the install runs in its own
directory with its own local config. The release notes say the zip is the
Lambda package, deployed by CD with Terraform.

What the v0.5.32 SAM build (`tmp/v32-listing.txt`) and the code show:
- **Gem loading.** `lambda_function.rb` does not require `bundler/setup`. It
  only puts `vendor/bundle/ruby/3.3.0` first on the RubyGems path and then
  requires gems by name, and nothing in `lib/` requires Bundler. So removing
  `.bundle` would not break loading. The SAM build does have a `.bundle/config`,
  so the zip keeps one with the same three settings, and anything that later
  runs Bundler inside the function sees the same configuration.
- **Git gems.** None. The `Gemfile` has only `rubygems.org` gems, and the SAM
  build has no `vendor/bundle/ruby/3.3.0/bundler/gems`.
- **Top-level files.** The SAM build copied the whole repository: `.github`,
  `bin`, `config.ru`, `docs`, `features`, `infra`, `openapi.yaml`, `openspec`,
  `perf`, `spec`, `trust.json` and others. At runtime the function reads only
  `lambda_function.rb`, `lib/`, the vendored gems and `collector.yaml` (the
  ADOT collector, through `OPENTELEMETRY_COLLECTOR_CONFIG_URI`). Nothing in
  `lib/` reads a file (no `File.read`, `YAML.load_file` or `__dir__` path).
  `config.ru` is only for `rackup`, and `openapi.yaml` is read only by tests.
  The five copied paths miss nothing the function reads, so the list does not
  change.
- **Vendor layout.** The SAM build has `bin`, `build_info`, `cache`, `doc`,
  `extensions`, `gems`, `plugins` and `specifications` under
  `vendor/bundle/ruby/3.3.0`. The Bundler install writes the same layout; only
  `cache` is removed.

Alternative considered: keep building with SAM and repack. Rejected: change 3
removes SAM, and the CD roles cannot use its output anyway.

### D8. `openapi.yaml` is its own asset, not in the zip

The release publishes `openapi.yaml` and `openapi.yaml.sha256`. The zip does not
contain it: the function never reads it (Context), and the ZAP job already
takes it from the release commit.

### D9. Deletion protection moves to detect-drift

This change does not turn on deletion protection. Both tfvars files keep
`table_deletion_protection = false`, and the logs-table Terraform test and the
inventory assertions are unchanged. The later change `detect-drift` sets it to
`true` and has the user apply it from main for each environment, gated by
`bin/tf-plan-check --release`, which already passes exactly
`deletion_protection_enabled` from `false` to `true` on the table (D4).

### D10. The CD role ARN is an environment variable

Each environment holds `AWS_DEPLOY_ROLE_ARN`: on `stage`, the shared root's
`cd_stage_role_arn` output; on `prod`, `cd_prod_role_arn`. An environment
variable overrides a repository variable of the same name. The runbook then
deletes the repository-level `AWS_DEPLOY_ROLE_ARN`, which today holds the prod
role, so a job whose environment lacks the variable fails at the credentials
step instead of getting the other environment's role. That role would refuse
the token anyway, because each role trusts one environment.
`vars.STAGE_STACK_NAME` is no longer read by any workflow. `PROD_STACK_NAME`
stays for `slo-report.yml`.

### D11. The release is published only after its assets are attached

With release immutability on (S5), GitHub locks a release's assets when it is
published, so every asset must be attached before then. The release step runs
`gh release create "$TAG" --verify-tag --title "$TAG" --notes-file <notes>
--generate-notes` with the four `dist/` files. `gh` creates the release as a
draft, uploads the files, and publishes it last. `--verify-tag` refuses to
create a tag that was not pushed. `TAG` comes from `env:`, and `GH_TOKEN` is
`github.token` (the job has `contents: write`). The `deploy-release` dispatch
stays the job's last step, so CD starts only after the release is published.
`softprops/action-gh-release` leaves the job.

Alternative considered: the existing action with `draft: true`, then
`gh release edit --draft=false`. Rejected: two steps where `gh release create`
does it in one, and one action fewer to pin.

An immutable release also locks its tag, so the tag of a published release
cannot be moved or reused. A bad release is fixed forward with a new patch tag,
as the runbook says.

### D12. Tests and traceability

| Requirement | Test |
| --- | --- |
| CD deploys each environment by applying a saved plan | `spec/workflows/cd_terraform_deploy_spec.rb`; `the-root-records-the-release-it-applied.tftest.hcl`, traced in `spec/infra/terraform_tests_spec.rb`; `spec/docs/deploy_with_terraform_docs_spec.rb` (runbook order) |
| The smoke checks, k6 and ZAP use the Terraform API endpoint | `spec/workflows/cd_terraform_deploy_spec.rb` |
| Release mode of the plan gate | `spec/bin/tf_plan_check_release_spec.rb`, fixture `spec/fixtures/tf_plan/release-code-update.json`; the summary scenario in `spec/workflows/cd_terraform_deploy_spec.rb` |
| The release job builds the Lambda zip without SAM | `spec/workflows/ci_release_zip_spec.rb` |
| A failed gate restores dev (MODIFIED) | `spec/workflows/cd_workflow_spec.rb` and `spec/workflows/cd_zap_spec.rb`, updated |
| A k6 job gates promotion (MODIFIED) | `spec/workflows/cd_k6_spec.rb`, updated |
| api-description, both (MODIFIED) | `spec/workflows/ci_workflow_spec.rb`, updated |
| package-lambda (MODIFIED) | `spec/bin/package_lambda_spec.rb`, updated |
| Broker records stage and prod deployments (MODIFIED) | `spec/workflows/pact_cd_spec.rb`, updated: "Prod smoke fails" also checks that `deploy-prod` calls no `infra/rollback.sh` |

## Security considerations

| ID | Severity | Finding | Disposition |
| --- | --- | --- | --- |
| S1 | Medium | CD deploys whatever commit a `v*` tag points at. The `release` job runs for any pushed `v*` tag, and `resolve` only checks the tag's form and resolves its commit; nothing checks that the commit is on main. With this change, that commit's root also runs `terraform plan` and `apply` while the CD role's credentials are in the job, so an unreviewed commit could reach AWS with them. Examples: an `external` data source, a provisioner, or a changed module source. | Needs code: task 6.3 makes `resolve` refuse a commit that is not on main, using `gh api repos/<repo>/compare/main...<sha>` and requiring status `identical` or `behind`, before any job that deploys. Tasks 1.8 and 6.3 test it. |
| S2 | Medium | The `prod` environment's required reviewers approve `deploy-prod` when the job is queued, before the prod plan exists. They approve without seeing the prod job summary of D4. A prod-only plan job would need the prod role, so it would also wait for approval. | Accepted by the user. The stage summary of the same release is visible before prod approval. Release mode fails a prod plan with any delete, replace, import, role change or table change, and every change the CD role cannot apply (D4), so the prod plan can hold only the function's update. |
| S3 | Low | Release mode writes resource addresses and attribute names into `$GITHUB_STEP_SUMMARY`, which GitHub renders as Markdown. A `for_each` key in the release root can put Markdown (a link, an image) into the summary a reviewer reads. | Needs code: task 6.4 writes the gate's output into the summary inside a fenced code block. Task 1.8 tests it. |
| S4 | Low | The URL that k6, ZAP and `bin/smoke` use is the release root's `api_endpoint` output. A release root could point k6 load or the ZAP scan at any `https://` host, or at the other environment's API. | Needs code: task 6.4 fails the smoke step unless the URL is exactly `https://<api id>.execute-api.eu-west-2.amazonaws.com`, with `<api id>` read from `api.ApiId` in `infra/terraform/inventory/greeter-http-<env>.json` of the main checkout (stage `lt3r6l2x4k`, prod `dhsuw1brrc`). The value is checked before it is used or written as `api_url`. `bin/zap-target` still refuses prod's host. Task 1.8 tests it. |
| S5 | Low | Release assets can be replaced after CI publishes them, by anyone with `contents: write`. `bin/package-lambda` checks the zip against a `.sha256` from the same release, so a swapped pair passes. This was true of the tarball too. | Needs code: task 7.4 adds a runbook step to turn on release immutability before CD is enabled, with a check that the setting is on, and the note that the tag of an immutable release cannot be reused, so a bad release is fixed forward with a new patch tag. Immutability locks the assets at publish, so task 5.1 creates the release as a draft, attaches all four files and then publishes it, and the dispatch runs only after that (D11). |
| S6 | Low | Release mode passes the function's updates. `lambda:UpdateFunctionConfiguration` lets a release change environment variables, handler, timeout, memory and layers. Layers are limited to the ADOT layer by the CD policy's `lambda:GetLayerVersion` statement, and the role by `iam:PassRole` and the gate. | Accepted: the configuration comes from reviewed code on main (S1), and the job summary lists each change. |
| S7 | Info | The plan file and plan JSON hold environment variable values and state attributes in clear. | Accepted: they are written under `tmp/` on the runner and never uploaded, and the gate prints no value. |
| S8 | Info | The release job installs gems from rubygems.org at release time. | Accepted: `deployment` mode installs exactly `Gemfile.lock`, whose `CHECKSUMS` section Bundler verifies. A lockfile change fails the install. |
| S9 | Info | `hashicorp/setup-terraform` downloads the Terraform binary, and `init` downloads the aws provider. | Accepted: the action is pinned by SHA, Terraform by exact version, and the provider by the committed lock file with `-lockfile=readonly`. The modules are pinned by commit. |

Checklist items with no finding:
- **The HTTP handler:** this change does not touch it, so OWASP API Top 10, input reflection, error leakage and log injection do not apply.
- **Telemetry:** no signal changes.
- **greeter-core:** the `Gemfile` and lockfile do not change.
- **Event payloads:** the dispatched tag is still validated in `resolve`, and the ledger tag in `restore-stage` before it is used. Both reach the shell only through `env:`.
- **Synthetic traffic:** k6 and ZAP are unchanged and still mark their requests.
- **Tokens and secrets:** no new secret. `bin/package-lambda` uses `github.token` with `contents: read`. The CD role ARN moves to environment variables (D10).
- **Workflow commands:** every gate line starts with `plan-check:` or a resource address, so none starts with `::`.
- **Action pins:** the one new action, `hashicorp/setup-terraform`, is pinned by SHA, checked by `bin/check-action-pins`.

## Risks / Trade-offs

- [The CD read lists are exact ARNs, and `aws iam simulate-principal-policy`
  cannot prove which calls the provider really makes] → The first CD plan in
  each environment is the proof. A missed read fails that plan with
  `AccessDenied` before anything is applied. The fix is a reviewed change to
  `policies/cd-deploy-<env>.json` and a shared apply. Until `detect-drift`
  changes the shared gate, `bin/tf-plan-check --shared` accepts only the
  adoption plan, so that shared plan is reviewed by eye: its only changes must
  be the `policy` of a role policy.
- [The Bundler-built zip leaves out a file the function needs at runtime] →
  SAM copied the whole repository (`CodeUri: ../`); the zip copies five paths.
  The first release goes to stage first: a missing file fails the smoke checks
  or the gate, and `restore-stage` puts the last good release back.
- [The good release's root predates `release_tag`] → Restore keeps the failed
  release's root (D5) and changes only the code.
- [A plan JSON holds environment variable values] → It is written under
  `tmp/` on the runner, never uploaded, and the gate prints no value.

## Migration Plan

The runbook section "Deploy and roll back with Terraform", in the user's order:
1. merge;
2. set `AWS_DEPLOY_ROLE_ARN` on `stage` and `prod` from the shared outputs, and
   delete the repository-level variable;
3. turn on release immutability (S5);
4. enable CD;
5. release.

It also has the roll-back steps: stage is restored by CD; prod is rolled back by
the user with the same Terraform steps and the last good tag. To undo this
change, disable CD and revert; the environments keep running the last applied
release.
