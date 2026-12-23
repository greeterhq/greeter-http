# Proposal

## Why

CI on main failed on 23 December 2026 (run 51275756639) in the step "Start DynamoDB Local (-sharedDb)" of the Functional Test job. Docker said `error from registry: Data limit exceeded` and exited with 125. The public ECR registry allows 500 GB of anonymous downloads a month for each IP address, and GitHub's runners share addresses. Waiting on the same runner does not help. The job passed when it was run again.

The step has one source for the image, so a refusal by that registry fails the job. The same image, with the same tag and digest, is also published on Docker Hub.

## What Changes

- The "Start DynamoDB Local (-sharedDb)" step of the Functional Test job in `.github/workflows/ci.yml` tries two references in this order and uses the first one that downloads:
  1. `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`
  2. `amazon/dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`

  Both have the same tag and digest, so they are the same image.
- Each download is one `timeout 120 docker pull --quiet <reference>`. A failure or a timeout of the first download leads to the second. Each failed download prints a `::warning::` line that names the registry image. When both fail, the step prints one `::error::` line, exits with a non-zero status and never calls `docker run`.
- The step has exactly one `docker run`. It uses the reference that downloaded and keeps `--rm -d --name ddb-local -p 8000:8000` and `-jar DynamoDBLocal.jar -inMemory -sharedDb`. The wait loop after it does not change.
- The logic stays in the `run` script of that step. No new action, no new script file, no AWS login, no secret and no new permission.
- `README.md` keeps its two commands on the public ECR image. One sentence is added to "Optional: integration specs against DynamoDB Local": CI uses the same digest from Docker Hub when public ECR refuses the download. The sentence does not contain the text `dynamodb-local`.
- In `.github/workflows/`, every occurrence of `dynamodb-local` is inside one of the two image names, and the digest is the one above.
- Tests: `spec/workflows/ci_dynamodb_local_spec.rb` replaces its two examples with four, one for each scenario. Three of them run the real `run` script with stubs for `docker`, `timeout`, `curl` and `sleep`. See tasks.md. They are written after approval of this proposal.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `dependency-scanning`: REMOVED requirement "CI starts DynamoDB Local from a pinned image on the public ECR registry". ADDED requirement "CI starts a pinned DynamoDB Local image from one of two registries". It is a REMOVED and an ADDED, not a MODIFIED or a RENAMED, because OpenSpec does not let a modified requirement drop the old scenarios.

## Non-goals

- Logging in to a registry.
- Caching the image.
- A retry on the same registry.
- Binding port 8000 to `127.0.0.1`.
- A failure when the wait loop ends without an answer.
- The `pactfoundation/pact-cli` image in `cd.yml`.
- Any change to the image, tag or digest, or to the README commands.
- Any change to `greeter-core`.

## Impact

- Repositories: `greeter-http` only. `greeter-core` is not affected.
- Files, in later steps after approval: `.github/workflows/ci.yml`, `README.md`, `spec/workflows/ci_dynamodb_local_spec.rb`.
- This step writes only files under `openspec/changes/dynamodb-local-second-registry/`.
- Runtime: a run where public ECR answers adds one `docker pull` before the `docker run` and nothing else. A run where it does not pays up to 120 seconds for the first attempt, inside the job's 15 minute timeout.
