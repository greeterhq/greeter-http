## MODIFIED Requirements

### Requirement: The shared root adopts the GitHub OIDC roles by import

`infra/terraform/shared` SHALL compose the `github-oidc-role` module at the
v0.2.0 commit, set once as the local `module_ref`, for
`greeter-http-cd-deploy` (the prod CD role), a new `greeter-http-cd-stage`,
`greeter-http-slo-report`, a new `greeter-http-drift` and a new
`greeter-http-plan`, keep its state at key `greeter-http/shared.tfstate`, and
adopt the two live roles and their inline policies with one import block each.
Each CD role SHALL trust exactly one subject, its own environment's.

#### Scenario: All three roles use the pinned module

- **WHEN** the shared root's `.tf` files are read
- **THEN** there are exactly five module blocks, `cd_prod_role`, `cd_stage_role`, `slo_report_role`, `drift_role` and `plan_role`, each with source `git::https://github.com/greeterhq/greeter-infra-modules.git//modules/github-oidc-role?ref=${local.module_ref}` and no other `ref`, with, comments ignored, exactly one assignment of `module_ref`, in a `locals` block, whose value is the string literal `6377b585b18405b632073899bdedde424a66c958`, and Terraform and the aws provider have the same constraints as `infra/terraform/greeter-http`

#### Scenario: The shared state has its own key

- **WHEN** the shared root's backend block and `backend/shared.hcl` are read
- **THEN** the backend block sets no argument, and the file sets bucket `greeterhq-tfstate-757721680185-eu-west-2`, key `greeter-http/shared.tfstate`, region `eu-west-2`, `encrypt = true`, `use_lockfile = true` and no `dynamodb_table`

#### Scenario: Four import blocks hold the live ids

- **WHEN** the shared root's import blocks are resolved with `shared.tfvars`
- **THEN** their targets are exactly the role and the inline policy of `cd_prod_role` and of `slo_report_role`, each once, `cd_stage_role` and `drift_role` have none, every id is built only from variables, and the ids equal the role names and `<role>:<policy>` names in `infra/terraform/inventory/shared.json`

#### Scenario: Role settings and trust match the decided roles

- **WHEN** `shared.tfvars` is planned under the mock provider
- **THEN** the prod CD role and the SLO role have the name, path, description, maximum session duration and inline policy name in `shared.json`, the stage CD role is `greeter-http-cd-stage` with path `/`, 3600 seconds and policy `greeter-http-cd-stage`, the drift role is `greeter-http-drift` with path `/`, 3600 seconds and policy `greeter-http-drift`, all four use the live OIDC provider ARN, and the subjects are exactly `[<prefix>:environment:prod]`, `[<prefix>:environment:stage]`, the live SLO subject and `[<prefix>:ref:refs/heads/main]` for the drift role, where `<prefix>` is `repo:greeterhq@343557488/greeter-http@1411751625`

#### Scenario: The adoption plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan that imports the four live resources, creates the stage CD role and its inline policy, and updates only the prod CD role's `assume_role_policy` and its inline policy's `policy`
- **THEN** it prints `plan-check: import 4, add 2, change 2, destroy 0` and exits 0

#### Scenario: The drift role plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan whose only changes create `module.drift_role.aws_iam_role.this` and `module.drift_role.aws_iam_role_policy.this`, with no import
- **THEN** it prints `plan-check: import 0, add 2, change 0, destroy 0` and exits 0

#### Scenario: The plan role plan passes the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan whose only changes create `module.plan_role.aws_iam_role.this` and `module.plan_role.aws_iam_role_policy.this`, with no import
- **THEN** it prints `plan-check: import 0, add 2, change 0, destroy 0` and exits 0

#### Scenario: A malformed plan role plan fails the shared gate

- **WHEN** `bin/tf-plan-check --shared` reads a plan that creates only one of `module.plan_role.aws_iam_role.this` and `module.plan_role.aws_iam_role_policy.this`, or creates both together with `module.drift_role`'s creates or with any other resource, or updates, deletes or replaces any resource alongside them, or imports any resource alongside them
- **THEN** it exits 1, prints `<address>: create missing` for the plan role resource the plan does not create, and names each resource outside the plan role plan's shape with its address and its action or attributes

#### Scenario: Any other change fails the shared gate

- **WHEN** the plan is neither the adoption plan nor the drift role plan: it also changes the SLO role or its policy, changes another attribute of the prod CD role, updates any resource alongside the drift role's creates, creates any other resource, imports any resource alongside the drift role's creates, deletes or replaces a resource, or imports fewer than the four live resources in an adoption plan
- **THEN** it exits 1 and names each resource address with its action or attributes
