# Proposal

## Why

A later change, `default-tags`, sets the AWS provider's `default_tags`
(`Service` and `Environment`) in `infra/terraform/greeter-http`. The first
apply after that change tags every taggable resource of the environment. The
two CD roles (`greeter-http-cd-stage`, `greeter-http-cd-deploy`) have no tag
write permission today, so that apply would fail with `AccessDenied` on the
first `TagResource` call. This change gives each CD role the tag permissions
for its own environment, and nothing wider, before `default-tags` can merge.

## What Changes

- In `infra/terraform/shared/policies/cd-deploy-stage.json` and
  `cd-deploy-prod.json`, three new statements:
  - `TagOwnResources`: `lambda:TagResource`, `iam:TagRole`, `kms:TagResource`,
    `dynamodb:TagResource`, `logs:TagResource`, `sns:TagResource`,
    `cloudwatch:TagResource`, `synthetics:TagResource` and `s3:TagResource` on
    exactly the 19 resources of the environment that take tags.
  - `TagApiPatch`: `apigateway:PATCH` on exactly the environment's API and its
    `$default` stage.
  - `TagApi`: `apigateway:POST` on exactly `arn:aws:apigateway:eu-west-2::/tags/`
    followed by each of those two ARNs, as they are (not URL-encoded).
- All three carry `ForAllValues:StringEquals` `aws:TagKeys`
  `["Service", "Environment"]` and `Null` `aws:TagKeys` `false`.
- No untag action, no `s3:PutBucketTagging`, no `apigateway:*` action.
- The spec checks of both policies change to require exactly this and nothing
  wider. `spec/support/slo_iam_check.rb` also changes, because it fails any
  `cloudwatch:` action outside the three SLO statements.
- `infra/terraform/shared/policies/README.md` and
  `docs/runbooks/adopt-terraform.md` describe the new statements and the apply.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `shared-iam-roles`: "Each CD role's policy allows a Terraform deploy of its
  own environment and nothing more" allows the tag statements, and a new
  requirement "Each CD role can tag only its own environment's resources with
  Service and Environment" specifies them.
- `slo-iam-policies`: "Each CD role can only read its own environment's SLO
  resources" allows `cloudwatch:TagResource` on the alarms, in `TagOwnResources`
  only.

## Non-goals

- Setting any tag, or changing `infra/terraform/greeter-http`. `default-tags`
  does that.
- Tagging the dashboard, the layer, inline policies, the API integration and
  route, the Lambda permission or bucket sub-resources: they take no tags.
- Changing the drift and plan roles. They already read tags.
- Any untag action, `s3:PutBucketTagging` or an `apigateway:*` action. The user
  removes a tag from `main`.
- Conditions on tag values, or tag-based access control.
- New Terraform validations or tests. The RSpec policy checks cover this change.
- Applying the shared root, committing, or running any command that reaches AWS.

## Impact

- Repos: greeter-http only. greeter-core is not affected (the `Gemfile` and
  lockfile do not change).
- Changed: the two CD policy files, `spec/support/cd_deploy_policy_check.rb`,
  `spec/infra/cd_deploy_policy_spec.rb`, `spec/support/slo_iam_check.rb`,
  `spec/infra/slo_iam_spec.rb`,
  `infra/terraform/shared/policies/README.md` and
  `docs/runbooks/adopt-terraform.md`.
- Merging starts no apply run: no path that triggers `.github/workflows/apply.yml`
  changes (its paths are `infra/terraform/greeter-http/**`, `bin/tf-plan-check`,
  `bin/package-lambda`, `.github/workflows/plan.yml` and `docs/slos.yaml`).
- AWS (applied by the user from `main`): the inline policies of
  `greeter-http-cd-stage` and `greeter-http-cd-deploy`. The change
  `default-tags` must not merge before that apply.
