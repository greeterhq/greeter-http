# Spec Delta

## ADDED Requirements

### Requirement: No tracked file mentions SAM tooling

A spec SHALL read every file `git ls-files` lists and fail when a line matches,
ignoring case, `sam deploy`, `sam build`, `sam local`, `aws-actions/setup-sam`,
`CloudFormation`, `describe-stacks` or `infra/template.yaml`, printing each file
and line. It SHALL skip `docs/adr/`, `openspec/`, `infra/terraform/inventory/`,
`CHANGELOG*`, `docs/runbooks/adopt-terraform.md`, `.talismanrc` and a named list
of spec files that test for absence, each with a one-line reason.

#### Scenario: A mention outside the excluded paths fails and is named

- **WHEN** the check runs on a temporary git repository whose tracked `README.md` has `sam build --use-container` on line 3
- **THEN** it reports one problem, naming `README.md:3` and the line
- Maps to: `spec/tooling/sam_tooling_mentions_spec.rb`

#### Scenario: Matching ignores case

- **WHEN** the check runs on a temporary git repository whose tracked `notes.md` has the lines `CloudFormation stack`, `aws cloudformation describe-stacks` and `see INFRA/TEMPLATE.YAML`
- **THEN** it reports all three lines, each with `notes.md` and its line number
- Maps to: `spec/tooling/sam_tooling_mentions_spec.rb`

#### Scenario: Excluded paths are not scanned

- **WHEN** the check runs on a temporary git repository where a file under each excluded path, `.talismanrc` and each allowlisted spec file have the line `sam deploy`, an untracked `scratch.md` has it too, and a tracked symlink points to a file outside the repository that has it
- **THEN** it reports no problem
- Maps to: `spec/tooling/sam_tooling_mentions_spec.rb`

#### Scenario: The repository mentions no SAM tooling outside the excluded paths

- **WHEN** the check runs on this repository
- **THEN** it reports no problem
- Maps to: `spec/tooling/sam_tooling_mentions_spec.rb`
