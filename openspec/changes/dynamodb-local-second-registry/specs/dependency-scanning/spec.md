## REMOVED Requirements

### Requirement: CI starts DynamoDB Local from a pinned image on the public ECR registry

**Reason**: CI on main failed on 23 December 2026 (run 51275756639) in the step "Start DynamoDB Local (-sharedDb)" of the Functional Test job. Public ECR answered "Data limit exceeded" and `docker run` exited with 125. The registry limits anonymous downloads per IP address, GitHub runners share addresses, and a single registry has no fallback. The requirement also forbids any other DynamoDB Local image in a workflow, which a second registry needs to allow.

**Migration**: Replaced by "CI starts a pinned DynamoDB Local image from one of two registries". The image, tag and digest do not change. The Functional Test job tries public ECR first and Docker Hub second, and the two `README.md` commands keep the public ECR image.

## ADDED Requirements

### Requirement: CI starts a pinned DynamoDB Local image from one of two registries

The `Functional Test` job SHALL start DynamoDB Local 3.3.2 with the digest `sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`, downloaded from `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local` or, only if that fails, from `amazon/dynamodb-local` on Docker Hub. If both fail, the step SHALL fail and start no container. The two `README.md` commands SHALL use the public ECR image. No workflow file and no line of `README.md` SHALL name another DynamoDB Local image.

#### Scenario: The public ECR image is used when it downloads

- **WHEN** the run script of the DynamoDB Local step of the `Functional Test` job is run with `bash -e`, with stubs for `docker`, `timeout`, `curl` and `sleep`, and the download of `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86` succeeds
- **THEN** the step exits 0, the `docker` calls are exactly `pull --quiet <public ECR reference>`, then `run --rm -d --name ddb-local -p 8000:8000 <public ECR reference> -jar DynamoDBLocal.jar -inMemory -sharedDb`, and nothing names Docker Hub

#### Scenario: Docker Hub is used when the public ECR download fails

- **WHEN** the same script is run and the first download fails, by a non-zero exit of `docker pull` or by a timeout
- **THEN** the step exits 0, prints one `::warning::` line that names the public ECR image, and the `docker` calls are exactly a pull of the public ECR reference (none when the timeout stub ended it), `pull --quiet amazon/dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`, then one `docker run` with the Docker Hub reference and the same other arguments

#### Scenario: The step fails when neither registry gives the image

- **WHEN** the same script is run and both downloads fail
- **THEN** the step exits with a non-zero status, prints one `::warning::` line for each image and exactly one `::error::` line, and the only `docker` calls are the two pulls, so `docker run` is never called

#### Scenario: The README uses the public ECR image and nothing names another image

- **WHEN** `README.md` and every file in `.github/workflows/` are read
- **THEN** each of the two `docker run` commands of `README.md` names the public ECR image with the same other arguments as the CI job, every occurrence of `dynamodb-local` in `README.md` is inside that reference, and every occurrence in `.github/workflows/` is inside the public ECR reference or the Docker Hub reference of this requirement, so no other image and no unpinned tag appears
