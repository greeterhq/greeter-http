# Design

## Context

See proposal.md for the motivation. Current state, read from the code:

- `.github/workflows/ci.yml` line 276 and `README.md` lines 181 and 441 start `amazon/dynamodb-local` with `-jar DynamoDBLocal.jar -inMemory -sharedDb`. `cd.yml` has five other `docker run` commands and no DynamoDB Local.
- `bin/tf-check` runs every command through `system(NO_AWS, *command)`. Nothing sets `TF_DATA_DIR`, so Terraform and tflint use each root's own `.terraform`. `REPO_DIR` is derived from the script's own directory, so a copy of the script in a temporary tree (as `spec/bin/tf_check_policy_spec.rb` makes) has its own repository root.
- `bin/availability-watch` accepts any value for which `max_seconds.to_i.positive?`. Its message says "a positive number". Its header comment says the watch runs for at most 3600 seconds, and nothing enforces it.
- `perf/cloudwatch_init_duration.rb` sets `PROFILE = ENV.fetch('AWS_PROFILE', <hard-coded profile>)` and always passes `--profile`.
- `.gitignore` ignores `/tmp/` (line 45), so `tmp/tf-check/` needs no new entry.

## Goals / Non-Goals

**Goals:**

- Each of D1 to D5 below is applied exactly as decided.
- Every new OpenSpec scenario maps to exactly one tagged RSpec example.

**Non-Goals:**

- Anything listed under Non-goals in proposal.md.
- A Dependabot or other automatic upgrade path for the DynamoDB Local digest.

## Decisions

### D1. DynamoDB Local comes from the public ECR registry, pinned by tag and digest

The Functional Test job and both README commands use exactly:

```
public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
```

The other docker arguments do not change: `--rm -d --name ddb-local -p 8000:8000` and `-jar DynamoDBLocal.jar -inMemory -sharedDb`. No file in `.github/workflows/` and no line of `README.md` keeps `amazon/dynamodb-local`.

Reason: the old reference has no tag, so every run gets whatever `latest` is on Docker Hub. The tag and digest make the run repeatable, and the digest holds even if the tag is moved. The digest is a multi-architecture index with amd64 and arm64, so the same reference works on the runners and on a Mac with Apple Silicon (checked by the reviewer on 22 December 2026: the tag `3.3.2` resolves to this digest on public ECR, and `amazon/dynamodb-local:3.3.2` on Docker Hub has the same digest).

Dependabot does not update this digest, so upgrades are by hand. `cd.yml` still pulls `pactfoundation/pact-cli` from Docker Hub by digest; that is out of scope.

Alternative considered: keep Docker Hub and add only a digest. Rejected: the decision moves to the public ECR registry.

### D2. `bin/tf-check` keeps each root's Terraform data outside the root

Every `terraform` and `tflint` call for a root gets `TF_DATA_DIR` set to the absolute path `<repo>/tmp/tf-check/<root>`, where `<repo>` is the repository that holds the script (`REPO_DIR`, not the working directory) and `<root>` is `greeter-http` or `shared`. A `TF_DATA_DIR` set by the caller is replaced. Nothing reads, writes or deletes the root's own `.terraform`. checkov and conftest get no `TF_DATA_DIR`: checkov scans the root's files and already skips `.terraform` by `--skip-path`, and conftest does not use Terraform data.

Reason, reproduced with Terraform 1.17.3: when `.terraform` holds a cached S3 backend, `terraform init -backend=false` asks for AWS credentials and fails. With a separate `TF_DATA_DIR`, init, validate and test pass. `/tmp/` is already in `.gitignore`.

The two Terraform test specs in `spec/infra` (`terraform_tests_spec.rb`, `terraform_shared_tests_spec.rb`) set the same `TF_DATA_DIR` in their `env`. They have the same protection, and in the CI "Terraform" job they reuse the downloads that `bin/tf-check` has already made.

The lock file stays in the root, so `-lockfile=readonly` behaves as before.

Guard (security review S5): before it runs any tool, including the policy checks, `bin/tf-check` resolves each root's data directory and exits 1 with `tf-check: <root> data directory is inside infra/terraform` when the real path is inside the real path of `infra/terraform`. The directory may not exist yet, so the guard resolves its deepest existing ancestor with `File.realpath` and appends the rest. A `tmp` or `tmp/tf-check` that links outside `infra/terraform` is allowed.

Alternative considered: delete the root's `.terraform` before init. Rejected: it destroys the user's cached backend and the next plain `terraform` call has to init again.

### D3. `bin/availability-watch` limits `max-seconds` to 1 to 3600

`max-seconds` must be a whole number from 1 to 3600, as an Integer or as a string of digits only. Anything else, such as `0`, `-5`, `3601`, `7200`, `"3600abc"`, `"1e3"` or an empty string, prints:

```
availability-watch: base URL must be https:// and max-seconds a whole number from 1 to 3600
```

and returns 2, sends no probe and creates no output file. 3600 is accepted. The same line is printed for a bad base URL, as the current message already covers both.

Reason: the script's header says the watch runs for at most 3600 seconds, the one prod probe allowed, and today `7200` runs for two hours and `"3600abc"` is read as 3600 by `String#to_i`.

Implementation notes for the apply step (security review S7): an Integer is accepted when it is in 1..3600. A String is accepted only when it matches `/\A0*\d{1,4}\z/` (with `\z`, not `$` or `\Z`, which accept a trailing newline), and is then converted with `to_i` and checked against 1..3600. It is not converted with `Integer()`, which reads `"0100"` as octal 64. A Float, `nil` and `true` are refused. The check happens before `File.open`, as the current check does, so no output file exists after a refusal.

### D4. `perf/cloudwatch_init_duration.rb` has no default profile

When `AWS_PROFILE` is set and not empty, `--profile` is passed as today. Otherwise no `--profile` is passed, the AWS CLI uses its own default credentials, and the report header prints `profile: default credentials`. When `AWS_PROFILE` is set but empty, the script also removes it from the environment of the `aws` and `terraform` calls: the AWS CLI reads an empty `AWS_PROFILE` as a profile with no name and fails with `The config profile () could not be found`. `README.md` says this, and its example uses `AWS_PROFILE=your-profile`. No real profile name is written anywhere in this change.

Reason: a profile name hard-coded in a shared script fails on any machine without that profile, and it points the script at one account without the user choosing it.

Before any AWS call, the script refuses an `AWS_PROFILE` (when not empty) or an `AWS_REGION` that starts with `-` or holds a control character: it prints `perf/cloudwatch_init_duration.rb: AWS_PROFILE and AWS_REGION must not start with "-" or hold a control character` and exits 2 (security review S10; the `AWS_REGION` part goes beyond the first decision and is approved).

`.kiro/settings/mcp.json` is unchanged. The existing examples in `spec/perf/cloudwatch_init_duration_spec.rb` set `AWS_PROFILE` to `test` and keep passing.

The D4 examples verify no OpenSpec scenario, so they carry no requirement or scenario tag, as the existing examples in that file.

### D5. Documentation only

`infra/terraform/shared/policies/README.md` says that checkov does not read a policy loaded with `file()`: checkov 3.4.14 passes a policy with Action `"*"` on Resource `"*"` loaded that way. The same policy written inline with `jsonencode` fails several IAM checks (nine in a run limited to the IAM policy checks). This was reproduced for this design in a scratch directory outside the repository, with `checkov -d` on one `file()` resource and one inline resource.

It then says which checks cover these policies instead, as read from the code:

| Check | What it covers |
|---|---|
| Variable validations of `cd_prod_policy_file` and `cd_stage_policy_file` in `infra/terraform/shared/variables.tf` | path under `policies/` or `tests/fixtures/` with no `..`; T4 (`Resource "*"` only for `logs:DescribeLogGroups`); T5 (`iam:PassRole` on the environment's function role only, to Lambda); no wildcard action, no `NotAction`, no `NotResource` |
| Variable validations of `drift_policy_file` | the path rule, T4, no wildcard action, `NotAction` or `NotResource`, and reads only. `module.plan_role` reads the same file, so they cover both roles |
| `spec/infra/cd_deploy_policy_spec.rb` | every ARN of the two CD policies against the inventories, no wildcard action, and no delete or create action except the two it lists by name: `s3:DeleteObject` for the state lock file and `kms:CreateGrant` through Lambda |
| `spec/infra/drift_policy_spec.rb` | the drift policy's reads against both inventories, its exact statements, and reads only |
| `spec/infra/slo_iam_spec.rb` | the CloudWatch statements of the CD policies, and `slo-report.json` as exactly one statement, Allow `cloudwatch:GetMetricData` on `*` |
| `spec/infra/plan_role_spec.rb` | the plan role takes `var.drift_policy_file` and keeps no copy |
| `spec/infra/terraform_shared_tests_spec.rb` | runs the `tests/*.tftest.hcl` files that make each validation fail on a bad fixture. It runs only with `GREETER_TERRAFORM_TESTS=1`, which the CI "Terraform" job sets (`ci.yml` line 384) |

`slo_report_policy_file` has only the path validation. Its `Resource "*"` is outside T4 and is checked by `slo_iam_spec.rb` alone. The new text must say so and must not claim that every policy file has T4.

`docs/runbooks/adopt-terraform.md` gets one short bullet in "When drift is reported", after the bullet on "Roll back prod": a local plan of the service root shows a change of the function's `filename`, because the stored path is the one on the GitHub runner; it is expected. The bullet does not go at the first local plan of the runbook: that step belongs to the first adoption, which does apply locally. It says that only `filename` is expected and that any other changed attribute is real, and that nothing is applied locally to clear it, as the runbook already says for drift (line 455) (security review S11).

### Closed without a change

- The release zip no longer contains repository files. There is nothing left to filter.
- The `lambda_zip` path cannot be the same on a Mac and on a runner, so the `filename` difference in a local plan is expected (see D5).
- The drift role shape in `bin/tf-plan-check` does not demand both creates, because a partly failed apply leaves one create to finish.

## Risks / Trade-offs

- [The digest is not updated automatically] → Upgrades are by hand, and the README and `ci.yml` must change together. The new spec examples fail if they differ.
- [`tmp/tf-check/<root>` keeps downloads between runs] → `tmp/` is ignored by git, and deleting it is safe, since the next init downloads again.
- [Callers who set `TF_DATA_DIR` on purpose lose it for `bin/tf-check`] → Intended: it is the only way the check cannot reach the root's own cached backend.
- [`bin/tf-check` run from a copy of the script] → The path comes from the script's own directory, as `REPO_DIR` does, so `spec/bin/tf_check_policy_spec.rb` keeps its isolation.
- [An existing 3600-second caller in the SIGINT example of `spec/bin/availability_watch_spec.rb`] → 3600 stays valid, so the example is unaffected.

## Security review

Read-only review of the design and of the current code. No command reached AWS and no AWS tool was run. Where a result below comes from a command, it was written to a file under `/tmp` and read from there. Severity is the effect if the finding were left as it is.

| Id | Area | Severity | Decision |
|---|---|---|---|
| S1 | Image: floating tag still accepted by the test | Low | Fixed in this proposal |
| S2 | Image: registry alias and tag not checked | Low | Checked by the reviewer |
| S3 | Image: port 8000 published on all interfaces | Low | Accepted |
| S4 | `bin/tf-check`: AWS and Terraform variables that still reach the tools | Low | Accepted |
| S5 | `bin/tf-check`: a symbolic link can point the data directory into a root | Low | Fixed in this proposal |
| S6 | `bin/tf-check`: nothing tests that `tmp/tf-check` stays ignored | Low | Fixed in this proposal |
| S7 | `bin/availability-watch`: inputs that pass the limit | Medium | Fixed in this proposal |
| S8 | `bin/availability-watch`: a probe can run past the limit | Low | Accepted |
| S9 | Init Duration script: unexpected account | Low | Accepted |
| S10 | Init Duration script: option injection through `AWS_PROFILE` and `AWS_REGION` | Low | Fixed in this proposal |
| S11 | Documentation: sentences that claim more than the checks give | Low | Fixed in this proposal |

### S1. A floating DynamoDB Local tag would pass the "no amazon/dynamodb-local" check (Low, fixed)

Evidence: `git grep` finds DynamoDB Local only at `.github/workflows/ci.yml:276` and `README.md:181` and `:441`, all `amazon/dynamodb-local` with no tag. Nothing else pulls DynamoDB Local: no Dockerfile or compose file is tracked, `cd.yml` pulls only `pactfoundation/pact-cli@sha256:...` (lines 261, 716, 925, 956, 988), and `.github/dependabot.yml` lists only `bundler` (line 3) and `github-actions` (line 14), so no tool bumps or rewrites the digest. After D1, a check that only looks for the string `amazon/dynamodb-local` would accept `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:latest`.

Decision: fixed. The requirement now bans any other DynamoDB Local image, and the second scenario requires every occurrence of `dynamodb-local` in `README.md` and `.github/workflows/` to be inside the pinned reference. Task 1.6 carries the example.

### S2. The registry alias and the tag are not verified by a test (Low, checked by the reviewer)

Evidence: the digest and the alias `public.ecr.aws/aws-dynamodb-local` come from the decision. This review did not query the registry. The reviewer did, on 22 December 2026: the tag `3.3.2` resolves to this digest on public ECR, the index holds amd64 and arm64 images, and `amazon/dynamodb-local:3.3.2` on Docker Hub has the same digest, so it is the same image as the one used today. Docker uses the digest and ignores the tag when both are given, so a tag that does not match the digest is not detected by Docker.

Decision: accepted. The digest fixes the content, and the tests compare the whole string, so the tag and the digest change together, by hand. An upgrade repeats the comparison with the Docker Hub digest.

### S3. Port 8000 is published on all interfaces (Low, accepted)

Evidence: `.github/workflows/ci.yml:275` and `README.md:180` and `:440` use `-p 8000:8000`, which binds all interfaces. DynamoDB Local accepts any credentials. On a developer machine the table is reachable from the local network while the container runs. On a runner the machine lasts one job.

Decision: accepted. D1 says the other docker arguments do not change, and the scenario keeps `-p 8000:8000`. A separate change can use `-p 127.0.0.1:8000:8000` in both places.

### S4. Variables that still reach the tools of `bin/tf-check` (Low, accepted)

Evidence: `bin/tf-check:39-42` removes `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` and `AWS_PROFILE`, points `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE` at the null device, and disables the metadata endpoint. Line 98 runs every tool with that overlay on the full environment, so these still reach `terraform` and `tflint`: `AWS_DEFAULT_PROFILE`, `AWS_ROLE_ARN`, `AWS_WEB_IDENTITY_TOKEN_FILE`, `AWS_CONTAINER_CREDENTIALS_*`, `AWS_BEARER_TOKEN_*`, `AWS_ENDPOINT_URL*`, `TF_CLI_ARGS*`, `TF_WORKSPACE`, `TF_TOKEN_*`. What keeps the tools off AWS is that init runs with `-backend=false`, the tests use a mock provider, `validate` is static, and neither `.tflint.hcl` sets `deep_check` (`grep` found none). With D2, a backend cached in the root's `.terraform` is no longer read at all, so this change reduces the exposure. The CI "Terraform" job has no AWS credentials, by the existing `terraform-stack` scenario.

Decision: accepted. Removing the other variables changes the existing requirement "Local Terraform checks run without AWS", which needs a MODIFIED delta, and this change allows only ADDED ones. Recommended follow-up: remove every `AWS_*` variable, `TF_CLI_ARGS*` and `TF_WORKSPACE` from the overlay.

### S5. A symbolic link can send the data directory into a root (Low, fixed)

Evidence: `bin/tf-check` has no code that creates or resolves a data directory today. Terraform creates `TF_DATA_DIR` itself and writes through a symbolic link, so a link at `tmp`, `tmp/tf-check` or `tmp/tf-check/<root>` moves the data to the target. A link to `infra/terraform/<root>/.terraform` would bring back the cached backend that D2 removes. A link to a directory outside `infra/terraform` is harmless to the roots: the lock file pins provider hashes (`-lockfile=readonly`) and module sources are pinned by commit, so a shared cache between two checkouts is re-resolved by init.

Decision: fixed for the case that defeats D2, by the guard in D2. A link that leaves `infra/terraform` stays allowed, because a `tmp` on another disk is a normal setup. The requirement has the sentence, the third `terraform-stack` scenario covers it, and task 1.2 carries the example.

### S6. Nothing tests that `tmp/tf-check` stays out of git (Low, fixed)

Evidence: `.gitignore:45` ignores `/tmp/`. `git check-ignore -v` reported that line for `tmp/tf-check/shared/providers/x` and for `tmp/tf-check/greeter-http/modules/modules.json`, and `git ls-files tmp` lists nothing. The existing scenario "Local Terraform files stay out of git" (`spec/infra/terraform_root_spec.rb:216-231`) checks `.terraform/`, `*.tfstate`, `*.tfplan`, `crash.log` and the lock files, not `/tmp/`. The data directory holds downloaded providers and modules, and with `-backend=false` no backend settings; no local `.terraform` existed to inspect. Only `git add -f` can commit it.

Decision: fixed. The fourth `terraform-stack` scenario asks `git check-ignore` about both paths. It passes today and guards a later edit of `.gitignore`.

### S7. Inputs that pass the 3600 second limit (Medium, fixed)

Evidence: `bin/availability-watch:50` accepts `max_seconds.to_i.positive?` and line 55 passes `max_seconds.to_i` on. So `7200` and `3601` run as written, `"3600abc"` becomes 3600, `"1e3"` becomes 1, `"+5"`, `" 5"` and `"5\n"` become 5, and `5.5` becomes 5. `true` has no `to_i` and raises. A design that used `\d+` with `$` or `\Z` would accept `"5\n"`, and one that used `Integer("0100")` would read octal 64. Results from a Ruby run of the proposed check, `/\A0*\d{1,4}\z/` with `\z` (output read from `/tmp`):

| Input | Result |
|---|---|
| `"3600"`, `"0003600"` | match, 3600 |
| `"3601"`, `"7200"` | match, then refused by the range check |
| `"10000"`, a string of 400 nines | no match, no `to_i` call |
| `" 5"`, `"5 "`, `"5\n"`, `"\n5"`, `"+5"`, `"-5"`, `"1_0"`, `"0x10"`, `"1e3"`, `"3600abc"`, `""`, full-width and Arabic-Indic digits | no match |
| `"0"`, `"00"` | match, then refused by the range check |
| 100 000 zeros then `5` | match, value 5 (matching a string of a million zeros took 0.008 s) |
| `3600.0`, `nil`, `true` | not an Integer |
| `10**30` | an Integer, refused by the range check |

`\d` matches ASCII digits only in Ruby, as the full-width and Arabic-Indic rows show. `String#to_i` on 100 000 digits took 0.012 s, and the four-digit bound keeps it off anything long. The operating system also limits the length of one argument.

Decision: fixed. D3 and the requirement now fix the exact form. The two scenarios list these values, and task 1.4 carries them, so a later change to a looser pattern fails the example.

### S8. A probe in flight can run past the limit (Low, accepted)

Evidence: the loop at `bin/availability-watch:71` tests the elapsed time before each probe, and line 73 sleeps 5 seconds after the last probe. A probe that starts just under the limit runs up to its open and read timeouts of 3 seconds each (line 38), then the sleep follows. The run can therefore take about 11 seconds more than `max-seconds`. The tool can also be started again, and nothing counts earlier runs.

Decision: accepted. The limit stops new probes after `max-seconds`, which is the protection the one prod probe needs, and `max-seconds` is not a promise about the exit time. A second run needs a person to start it, as the cutover runbook does. The requirement speaks of the value accepted, not of the exit time.

### S9. Without a default profile the script can use another account (Low, accepted)

Evidence: today `perf/cloudwatch_init_duration.rb:27` always selects one profile. After D4 the AWS CLI picks credentials by its own order (environment variables, the default profile, or an instance role), and `terraform output` on line 45 uses the same ones. The script calls only `aws logs filter-log-events` (line 61), on a log group named from a validated function name (line 39), with the filter `Init Duration`, so it reads a few REPORT lines and writes nothing. `spec/perf/cloudwatch_init_duration_spec.rb` makes the `aws` stub fail any other call, so the read-only property is tested already. If the credentials belong to another account, the log group is not found and the script stops, unless a function of the same name exists there.

Decision: accepted. The header already prints the profile or `default credentials` (line 73), the impact is a read of Init Duration lines, and an account check would add an AWS call. Task 3.2 makes the README say that default credentials can be any account and that `AWS_PROFILE` chooses one.

### S10. Option injection through `AWS_PROFILE` and `AWS_REGION` (Low, fixed)

Evidence: line 31 builds an argument array and line 32 runs it with `Open3.capture3(*cmd)`, so no shell reads the values and no shell injection is possible. Each value is still one argument after `--profile` or `--region`. A value such as `--endpoint-url=...` would reach the AWS CLI as the next argument; how the CLI treats it was not tested, because running `aws` is outside this review. A control character would also be printed raw in the header (line 73), which lets a value write terminal escape sequences.

Decision: fixed. The script refuses a non-empty `AWS_PROFILE`, and an `AWS_REGION`, that starts with `-` or holds a control character, before any AWS call (D4). Task 1.5 carries one example. The `AWS_REGION` part was not in the first decision; it is the same hole in the same line, and it is approved.

### S11. Documentation that claims more than the checks give (Low, fixed)

Evidence and decision, per sentence:

- The checkov statement was reproduced on one resource type, `aws_iam_role_policy`, with checkov 3.4.14. It must say that, and must not say that checkov checks nothing in the shared root. `bin/tf-check` says it scans the root only and leaves the modules to their own repository (header, line 21).
- Three of the four policy variables have T4 and the other rules. `slo_report_policy_file` has only the path rule (`variables.tf:290-298`), and its `Resource "*"` is checked by `slo_iam_spec.rb` alone. The text must not say that every policy file has T4.
- The Terraform test specs run only with `GREETER_TERRAFORM_TESTS=1`, which the CI job sets. The text says so.
- The README sentence on default credentials must name the AWS CLI's own credential order and say that it can be another account (S9).
- The runbook bullet must limit "expected" to `filename`, as `adopt-terraform.md:457-459` does, and must not suggest a local apply (tasks 3.2 to 3.4).

None of the checks replaces a person reading a change to a policy file, and the policies README must not say that it does.

