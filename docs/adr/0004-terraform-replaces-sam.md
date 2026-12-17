# 4. Terraform replaces SAM, adopting the live resources by import

## Status

Accepted (2026-12-17)

## Context

greeter-http was deployed with SAM: `infra/template.yaml` built the
CloudFormation stacks `greeter-http-stage` and `greeter-http-prod`. Wave 2
Card 7 moves the service to Terraform, composed from the greeter-infra-modules
v0.1.0 modules (`kms-key`, `dynamodb-counter`, `lambda-http-api`,
`observability`).

Each stack holds data that must survive the move: the greeting-counter table,
the KMS key that encrypts the logs, the topic, the bucket and the function's
environment variables, and the log groups themselves. Recreating the
resources would lose the table's counts, leave data encrypted under a key
Terraform does not own, and give the API a new id and URL.

Release v0.5.32 (change `retain-stack-resources`) set `DeletionPolicy: Retain`
and `UpdateReplacePolicy: Retain` on every resource, and SAM copies both to the
resources it generates. Deleting a stack now leaves every resource in place,
with no owner.

## Decision

- **Adopt, do not recreate.** `infra/terraform/greeter-http` imports every
  live resource with one `import` block each: 33 per environment, including
  those CloudFormation did not list (the route, the integration, the role
  policies and attachments, and the bucket configuration resources). Every
  module input is the live value recorded in `infra/terraform/inventory/`.
  The import ids come from `stage.tfvars` and `prod.tfvars`. The root never
  runs `terraform import`; the import blocks are part of the plan, and the
  first apply adopts the resources.
- **An allow-list of updates.** The first plan may update only what the
  allow-list in design.md D6 names, each attribute with its exact before and
  after value, and `bin/tf-plan-check` fails on anything else (a create, a
  destroy, a replacement, any other attribute or any other value):
  - the Lambda function's `source_code_hash` and `filename`: AWS does not give
    back the stored hash, so Terraform uploads the package built from the
    release the environment already runs (`bin/package-lambda`);
  - the canary's `zip_file`: the module packages the canary script itself, so
    Terraform uploads its zip;
  - import side effects that set the configured value again: the Lambda
    function's `publish` and the canary's `delete_lambda` and `start_canary`
    (Terraform-only arguments that import leaves null), the canary's
    `GREETER_BASE_URL` restored from the live API endpoint (GetCanary does not
    return environment variables), and the API's `version` cleared from the
    `"1.0"` SAM set.
- **State in S3 with lock files.** The state bucket
  `greeterhq-tfstate-757721680185-eu-west-2` was created with the AWS CLI,
  outside Terraform, so the state never holds the bucket that stores it. Each
  environment has its own key (`greeter-http/stage.tfstate`,
  `greeter-http/prod.tfstate`), encryption on, and an S3 lock file
  (`use_lockfile = true`) instead of a DynamoDB lock table.
- **The cutover is checked, not trusted.** A rehearsal plan per environment runs
  while both stacks still exist and is never applied. During each cutover,
  `bin/data-snapshot` and `bin/data-compare` check that no data was lost, and
  `bin/availability-watch` records whether the service answered. The order and
  the recovery at each step are in `docs/runbooks/adopt-terraform.md`.

## Consequences

- The deployed resources keep their names, ids, data and URLs. The only
  changes on the first apply are the updates on the allow-list (design.md D6).
- The state bucket's settings are not managed by any code here. The runbook
  checks its versioning, public access block, default encryption and TLS-only
  policy before first use.
- The state holds the function's environment variables and every resource id.
  The bucket is encrypted, and nothing secret is in those variables.
- Until change `deploy-with-terraform`, CD still deploys with SAM. `cd.yml` is
  disabled from the stage cutover until that change has merged, so nothing
  deploys in between.
- Retained resources keep their CloudFormation `aws:` tags. AWS manages those
  tags and the provider ignores them, so they cause no change.
- Module-computed values (the IAM and KMS policies, the dashboard body, the
  alarm definitions) are checked only by the plan gate on the real plan, since
  a Terraform test cannot read inside a module.
