# stack-retention Specification

## Purpose
Guarantees that deleting the greeter-http CloudFormation stack, or replacing a
resource in it, leaves every physical resource in place, so the resources can
be adopted by another tool such as Terraform.

## Requirements

### Requirement: Every template resource is retained

Every resource in `infra/template.yaml`, including resources that have a
`Condition`, SHALL set `DeletionPolicy: Retain` and
`UpdateReplacePolicy: Retain`. Adding these attributes SHALL NOT change any
resource property. Deleting the stack SHALL delete no resource, including the
resources SAM generates from `AWS::Serverless::*` resources.

#### Scenario: Every resource has both retain attributes

- **WHEN** the SAM template is parsed
- **THEN** every entry under `Resources`, including the conditional `PagingEmailSubscription`, has `DeletionPolicy` equal to `Retain` and `UpdateReplacePolicy` equal to `Retain`

#### Scenario: A resource missing either attribute is reported by name

- **WHEN** the retention check runs against a set of resources in which one resource lacks `DeletionPolicy` and another lacks `UpdateReplacePolicy`
- **THEN** the check reports the logical names of exactly those two resources

#### Scenario: Generated resources inherit the attributes

- **WHEN** the SAM template is parsed
- **THEN** every `AWS::Serverless::*` resource has `DeletionPolicy: Retain` and `UpdateReplacePolicy: Retain`, and no `AWS::Serverless::Function` sets `DeploymentPreferences` (the case in which SAM does not copy the attributes to generated resources)
