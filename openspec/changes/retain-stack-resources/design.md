# Design

## Context

`infra/template.yaml` has 21 resources and one condition (`HasAlarmEmail`,
used by `PagingEmailSubscription`). Two are SAM resources:

- `GreeterFunction` (`AWS::Serverless::Function`) generates the function role
  and the Lambda permission for its `PostGreeting` HttpApi event.
- `HttpApi` (`AWS::Serverless::HttpApi`) generates the API and its `$default`
  stage.

None of the 21 sets `DeletionPolicy` or `UpdateReplacePolicy`. Existing infra
specs (`spec/infra/template_stack_spec.rb`, `template_telemetry_spec.rb`) load
the template with `YAML.safe_load_file(..., aliases: true)`, which keeps
CloudFormation short tags as plain strings, and tag examples with
`requirement:` and `scenario:` metadata.

## Goals / Non-Goals

**Goals:**
- Both attributes, set to `Retain`, on every top-level resource.
- A test that names every resource that lacks either attribute.

**Non-Goals:**
- Translating the template with the SAM translator inside the test suite.
- Any change to `infra/terraform/`.

## Decisions

### Attributes go on every resource, not only the stateful ones

Terraform imports every live resource, so every resource must survive stack
deletion. Retaining only the table and key would leave the alarms, dashboard,
canary and API to be deleted and recreated, which the adoption rules forbid
("adoption creates nothing and destroys nothing").

### Generated resources are covered by SAM's documented propagation

The SAM developer guide ("Resource attributes supported by AWS SAM",
https://docs.aws.amazon.com/serverless-application-model/latest/developerguide/sam-specification-resource-attributes.html)
states that `Condition`, `DeletionPolicy` and `UpdateReplacePolicy` are copied
to all generated CloudFormation resources. The listed exceptions do not apply
here except one to guard: when a function sets `DeploymentPreferences`, the
CodeDeploy resources and their role do not get the attributes. The template has
no `DeploymentPreferences`, and the test asserts that it stays that way.

Alternative considered: run `sam validate` or the SAM translator in RSpec and
inspect the generated resources. Rejected because it adds a Python tool to the
Ruby test run for a behaviour SAM documents.

### The retention check is a helper inside the new spec file

The new file `spec/infra/template_retention_spec.rb` defines one helper that
takes a `Resources` hash and returns the logical names missing either
attribute (value other than `Retain` counts as missing). The first scenario
expects the helper to return `[]` for the real template, so a failure prints
the offending names. The second scenario runs the same helper on an in-memory
hash. This keeps the check out of `lib/`, which holds application code only.

The second scenario's example passes as soon as it is written, because it
tests the helper rather than the template. The first and third examples are
the red tests: they fail with expectation failures before group 2.

### Placement of the attributes

Each pair goes at resource level, directly after the resource's `Type:` line
(after `Condition:` for `PagingEmailSubscription`), so the diff against `main`
is added lines only.

## Risks / Trade-offs

- [After this change, a stack deletion for any other reason orphans every
  resource] → Expected for Card 7; recorded in the proposal's Impact.
- [Someone later adds a resource without the attributes] → The first scenario
  fails and names it.
- [Someone later adds `DeploymentPreferences`] → The third scenario fails.
- [`EncryptionKey` and `CanaryArtifactsBucket` retained after stack deletion
  keep costing money until Terraform adopts them] → Intended; they must not be
  recreated.

## Security considerations

Review against `.kiro/steering/security-review.md`. This change adds two
resource attributes to `infra/template.yaml` and one spec file. It changes no
handler, IAM policy, workflow or dependency.

| ID | Severity | Finding | Needs code | Disposition |
| --- | --- | --- | --- | --- |
| S1 | Info | Retaining `EncryptionKey` prevents CloudFormation from scheduling the key for deletion. Without it, stack deletion would leave the log groups, canary bucket objects, SNS topic and Lambda environment variables encrypted under a key pending deletion. | No | Keep the decision to retain every resource. |
| S2 | Medium | `Retain` stops CloudFormation deleting or replacing a resource, and nothing else. `infra/cd-deploy-policy.json` still grants the CD role direct delete actions, among them `dynamodb:DeleteTable`, `kms:ScheduleKeyDeletion`, `logs:DeleteLogGroup` and `cloudformation:DeleteStack`. The inventory records `DeletionProtectionEnabled: false` on the table in both stacks. | Yes, outside this change | Decided: the change deploy-with-terraform turns on deletion protection for both tables and replaces the CD policy with a Terraform deploy policy without these delete actions (T4, T5). Not in this change. |
| S3 | Medium | Between stack deletion and Terraform import, the resources have no IaC owner and CloudFormation drift detection no longer covers them. The retained IAM roles (the generated function role and `CanaryRole`) keep their permissions. A `sam deploy` to either stack name in that window would create a new stack. It would duplicate the unnamed table, key and bucket, and fail on the fixed names (log groups, dashboard, canary). | Yes, outside this change, if the CD deploy must be disabled in code | Decided: CD runs only from a release tag. The user disables cd.yml (gh workflow disable) before deleting the stage stack and enables it again only after deploy-with-terraform has merged and the shared roles are applied. No tag is pushed in that window. |
| S4 | Low | Retention keeps the template's existing wildcard grants unchanged: `CanaryRole` `s3:ListAllMyBuckets` and `cloudwatch:PutMetricData` on `*`, the X-Ray statement on `*` (accepted in ADR 0003), and the key policy's `kms:*` for the account root. This change adds no wildcard. | No | Carry to the Terraform adoption card; no property change here. |
| S5 | Low | The new spec parses the template. An unsafe YAML load (`YAML.load_file` or `YAML.unsafe_load_file`) can instantiate arbitrary objects. | Yes | Task 1.3. Use `YAML.safe_load_file(..., aliases: true)` with no `permitted_classes`, as the existing infra specs do. |
| S6 | Info | The retained `PagingEmailSubscription` keeps its subscriber address in SNS. The Terraform rules forbid writing an email address to any file. | No | Neither stack has a live subscription (inventory topic_subscriptions is empty), so PagingEmailSubscription does not exist and alarm_email stays empty. |

Not applicable to this change: OWASP API Top 10 for the handler, input
reflection, error leakage and log injection (no handler code changes);
telemetry content (no signal changes); dependency confusion on greeter-core
(the `Gemfile` and lockfile are unchanged); new tokens or secrets, action
pinning and event payloads (no workflow changes); synthetic traffic (no new
tooling. The existing canary already sends `x-greeter-synthetic: true` and
keeps running after stack deletion because it is retained).

## Migration Plan

The user deploys the template through the normal SAM pipeline to both stacks
before deleting them. CloudFormation applies attribute-only changes without
touching the resources. Rollback is reverting the commit and redeploying.
