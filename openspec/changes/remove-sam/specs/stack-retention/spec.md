# Spec Delta

## REMOVED Requirements

### Requirement: Every template resource is retained

**Reason**: `infra/template.yaml` is deleted by this change, and both
CloudFormation stacks were deleted at the cutover with every resource retained
and adopted by `infra/terraform/greeter-http`. Table deletion protection is
pinned by terraform-stack "Every module input reproduces the live value"
(deletion protection `true`) and checked nightly by drift-detection "Each table
must have deletion protection on".

**Migration**: `spec/infra/template_retention_spec.rb` is deleted. This is the
capability's only requirement, so the change sets `retire_capabilities: true`
and archive deletes `openspec/specs/stack-retention/spec.md`.
