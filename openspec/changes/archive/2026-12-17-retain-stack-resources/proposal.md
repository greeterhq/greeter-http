# Proposal

## Why

Wave 2 Card 7 moves greeter-http from SAM to Terraform. The CloudFormation
stacks `greeter-http-stage` and `greeter-http-prod` will be deleted and
Terraform will then adopt the live resources with import blocks. Today no
resource in `infra/template.yaml` sets `DeletionPolicy`, so deleting a stack
would delete the table, the KMS key, the log groups, the API and everything
else that Terraform is meant to import.

## What Changes

- Every resource in `infra/template.yaml`, including the conditional
  `PagingEmailSubscription`, gains `DeletionPolicy: Retain` and
  `UpdateReplacePolicy: Retain`.
- The two SAM resources (`GreeterFunction`, `HttpApi`) carry the same two
  attributes. SAM copies both to every resource it generates from them: the
  function role, the Lambda permission for the `PostGreeting` event and the
  HTTP API stage.
- No resource property, parameter, condition or output changes.
- New RSpec examples in `spec/infra/` check the attributes.

## Capabilities

### New Capabilities

- `stack-retention`: guarantees that deleting or replacing a resource in the
  greeter-http CloudFormation stack leaves the physical resource in place.

### Modified Capabilities

None. `spec/infra/template_stack_spec.rb` verifies `request-telemetry`
("The function is told its stack name"). That capability covers telemetry
signals, so a resource-retention requirement does not fit there.

## Non-goals

- Deleting the stacks, running Terraform, or importing anything. The user runs
  those steps.
- Any Terraform code under `infra/terraform/`.
- Changing any resource property, parameter, condition or output.
- Changing the release version. The user releases separately.

## Impact

- Repos: greeter-http only. greeter-core is not affected.
- Files: `infra/template.yaml` (attribute lines only), a new spec file under
  `spec/infra/`, and the new `stack-retention` spec.
- Deploys: the next SAM deploy updates stack metadata only. CloudFormation
  does not replace or modify a resource when only `DeletionPolicy` or
  `UpdateReplacePolicy` changes.
- After this change, deleting either stack leaves every resource in the
  account. Anyone deleting the stack for another reason must clean up by hand.
