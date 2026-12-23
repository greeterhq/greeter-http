# Proposal

## Why

Four small defects in CI and local tooling came up while working on the Terraform roots:

- The Functional Test job and the README start DynamoDB Local from `amazon/dynamodb-local` on Docker Hub, an unpinned `latest` tag.
- `bin/tf-check` runs `terraform init -backend=false` in each root. When the root's own `.terraform` holds a cached S3 backend, init asks for AWS credentials and fails. This was reproduced with Terraform 1.17.3.
- `bin/availability-watch` accepts any `max-seconds` above zero, and `"3600abc"` and `"1e3"` are read as 3600 and 1. The script says the watch runs for at most 3600 seconds, but nothing enforces it.
- `perf/cloudwatch_init_duration.rb` falls back to a hard-coded AWS profile when `AWS_PROFILE` is not set.

Two documents also leave out facts a reader needs: that checkov does not read a policy loaded with `file()`, and that a local plan of the service root shows a change of the function's `filename`.

## What Changes

- `.github/workflows/ci.yml` and both `docker run` commands in `README.md` use `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`. No other docker argument changes.
- `bin/tf-check` sets `TF_DATA_DIR` to `<repo>/tmp/tf-check/<root>` for every `terraform` and `tflint` call of a root, replacing any value from the caller. The root's own `.terraform` is no longer used. It exits 1 before any tool runs when that directory resolves inside `infra/terraform`.
- `bin/availability-watch` accepts `max-seconds` only as a whole number from 1 to 3600 and refuses anything else with one fixed message, status 2, no probe and no output file.
- `perf/cloudwatch_init_duration.rb` has no default profile. It passes `--profile` only when `AWS_PROFILE` is set and not empty, removes an empty `AWS_PROFILE` from the environment of its `aws` and `terraform` calls, and refuses an `AWS_PROFILE` or `AWS_REGION` that starts with `-` or holds a control character.
- `infra/terraform/shared/policies/README.md` states the checkov limit and names the checks that cover the policy files instead. `docs/runbooks/adopt-terraform.md` gets one bullet on the `filename` change in a local plan.
- The fake tools in `spec/fixtures/tf_check/bin` also log `TF_DATA_DIR`. The two Terraform test specs in `spec/infra` set the same `TF_DATA_DIR`.

Nothing else changes. Closed without a change (see design.md): the release zip contents, the `lambda_zip` path on a Mac and on a runner, and the drift role shape in `bin/tf-plan-check`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `dependency-scanning`: ADDED requirement "CI starts DynamoDB Local from a pinned image on the public ECR registry".
- `terraform-stack`: ADDED requirement "Terraform checks keep their data outside the roots".
- `terraform-cutover`: ADDED requirement "The availability watch accepts at most 3600 seconds".

The perf script change (D4) and the two documentation changes (D5) add no requirement.

## Non-goals

- `cd.yml` still pulls `pactfoundation/pact-cli` from Docker Hub by digest.
- Dependabot does not update the DynamoDB Local digest. Upgrades are by hand.
- No change to `bin/tf-plan-check`, `bin/package-lambda`, `.github/workflows/plan.yml`, `apply.yml` or `cd.yml`, `docs/slos.yaml`, or anything under `infra/terraform/greeter-http/`. A change there would start a plan or an apply.
- No change to `.kiro/settings/mcp.json`.
- No code or workflow runs AWS, `sam`, `gh`, or `terraform init`, `plan`, `apply` or `import` against a backend as part of this change.

## Impact

- Repositories: `greeter-http` only. `greeter-core` is not affected.
- Files: `.github/workflows/ci.yml`, `README.md`, `bin/tf-check`, `bin/availability-watch`, `perf/cloudwatch_init_duration.rb`, `infra/terraform/shared/policies/README.md`, `docs/runbooks/adopt-terraform.md`.
- Tests: new and extended files under `spec/` (see tasks.md group 1).
- CI: the Functional Test job pulls from the public ECR registry instead of Docker Hub.
