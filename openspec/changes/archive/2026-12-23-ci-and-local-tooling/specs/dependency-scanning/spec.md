## ADDED Requirements

### Requirement: CI starts DynamoDB Local from a pinned image on the public ECR registry

The `Functional Test` job of `.github/workflows/ci.yml` and both `docker run` commands of `README.md` SHALL start DynamoDB Local from `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`. No file in `.github/workflows/` and no line of `README.md` SHALL name `amazon/dynamodb-local` or any other DynamoDB Local image.

#### Scenario: The CI job uses the pinned image

- **WHEN** the `Functional Test` job of `.github/workflows/ci.yml` is read
- **THEN** its `docker run` step names exactly `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86` and keeps `--rm -d --name ddb-local -p 8000:8000` and `-jar DynamoDBLocal.jar -inMemory -sharedDb`

#### Scenario: The README uses the CI image and nothing names amazon/dynamodb-local

- **WHEN** `README.md` and every file in `.github/workflows/` are read
- **THEN** each of the two `docker run` commands of `README.md` names the same image as the CI job, with the same other arguments, and every occurrence of `dynamodb-local` in `README.md` and in `.github/workflows/` is inside that image reference, so neither `amazon/dynamodb-local` nor an unpinned `aws-dynamodb-local` tag appears
