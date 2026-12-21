# cost-on-pull-request Specification

## Purpose
Each pull request gets one Infracost comment with the monthly cost of stage and prod, from a job with no AWS access that passes the Infracost token to one step only.

## Requirements

### Requirement: The Cost workflow runs on pull requests with least privilege and no AWS access

`.github/workflows/cost.yml` SHALL run on `pull_request` (`opened`,
`synchronize`, `reopened`) with top-level `permissions` `{}` and one job,
`Infracost`, with `contents: read` and `pull-requests: write` only. The job
SHALL have no AWS access and no `env` that sets an `AWS_`, `TF_VAR_` or `GIT_`
name. It SHALL check out the base and the head without persisted credentials
and scan the root of each. It SHALL NOT be a required check.

#### Scenario: Trigger, permissions and job

- **WHEN** `.github/workflows/cost.yml` is read
- **THEN** its only trigger is `pull_request` with `types` exactly `opened`, `synchronize` and `reopened`, there is no `pull_request_target`, `workflow_dispatch` or `schedule`, the top-level `permissions` is `{}`, `jobs` has exactly one job whose `name` is `Infracost`, its `permissions` are exactly `contents: read` and `pull-requests: write`, its `runs-on` is `ubuntu-24.04`, its `timeout-minutes` is `10`, and its steps are, in this order: the checkout of the base, the checkout of the head, the step "Check the Infracost token" and the step that runs `infracost/actions/diff`

#### Scenario: The job has no AWS access

- **WHEN** the workflow, the job and every step of `cost.yml` are read
- **THEN** no `permissions` block grants `id-token`, no step `uses` `aws-actions/`, the job has no `environment`, no `env` key at the workflow, job or step level starts with `AWS_`, `TF_VAR_` or `GIT_`, and no text of the file mentions `vars.AWS` or `AWS_PLAN_ROLE_ARN`

#### Scenario: Base and head are checked out without credentials and the root is scanned

- **WHEN** the two checkout steps and the diff step of `cost.yml` are read
- **THEN** one `actions/checkout` has `ref` `${{ github.event.pull_request.base.sha }}` and `path` `base`, the other has `ref` `${{ github.event.pull_request.head.sha }}` and `path` `head`, both have `persist-credentials: false`, the diff step has `base-path` `base` and `head-path` `head`, and it has no `project` input and no path below the checkout root

#### Scenario: Infracost is not a required check

- **WHEN** the section "Cost on pull request" of `docs/runbooks/adopt-terraform.md` is read
- **THEN** it says that the check `Infracost` is not a required status check, and it holds no `gh api` command that edits the ruleset

### Requirement: The Infracost token is checked in one step and passed in one other

The step "Check the Infracost token" SHALL compare the secret to `''` in its
only `env` entry, write `present=true` or `present=false`, and for `false` print
one fixed `::notice::` line and exit 0. The diff step SHALL run only when
`present` is `true` and SHALL be the only step that passes the secret's value,
as its `api-key` input. No other step, the job `env` or the workflow `env` SHALL
name the secret.

#### Scenario: The check step has only the comparison in its env

- **WHEN** the step "Check the Infracost token" is read
- **THEN** it has an `id`, no `uses`, no `with`, and its `env` is exactly `HAS_TOKEN` with the value `${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN != '' }}`, and its `run` body holds no `${{`

#### Scenario: An empty token writes a fixed notice and the job passes

- **WHEN** the `run` body of the check step runs sealed with `HAS_TOKEN` set to `false`
- **THEN** it exits 0, `$GITHUB_OUTPUT` holds exactly the line `present=false`, its standard output is exactly the one line `::notice::The Infracost token is empty (a fork or Dependabot pull request, or the secret is not set), so the cost estimate is skipped.`, and its standard error is empty

#### Scenario: Only the word true counts as a token

- **WHEN** the `run` body of the check step runs sealed with `HAS_TOKEN` set to `true`, and again with `HAS_TOKEN` empty, unset, `True`, `1` and `yes`
- **THEN** the run with `true` exits 0, writes exactly `present=true` and prints nothing, and each of the others exits 0, writes exactly `present=false` and prints the same fixed notice

#### Scenario: The diff step runs only when the token is present

- **WHEN** the diff step of `cost.yml` is read
- **THEN** it comes after the check step, its `if` is exactly `steps.<id of the check step>.outputs.present == 'true'`, its `uses` starts with `infracost/actions/diff@`, its `with.api-key` is exactly `${{ secrets.INFRACOST_CLI_AUTHENTICATION_TOKEN }}`, it has no `env`, and its `with` has exactly the keys `api-key`, `version`, `base-path` and `head-path`, so no `github-token`, `repo-url`, `pr-number`, `github-owner` or `github-repo` input can point the comment or the token at another repository

#### Scenario: The token is named in two places only

- **WHEN** every file under `.github/workflows` is parsed as YAML and every key and value in it is searched for `INFRACOST_CLI_AUTHENTICATION_TOKEN`, in any letter case because GitHub reads secret names case-insensitively, and for the `secrets['…']` bracket form of the same name (YAML comments are not parsed, so they are not counted)
- **THEN** the name occurs exactly twice in the repository's workflows, in the `HAS_TOKEN` entry of the check step and in the `api-key` input of the diff step, and not in the workflow `env`, the job `env`, any other step or any other workflow file, and a fixture that names it as `secrets.infracost_cli_authentication_token` or `secrets['INFRACOST_CLI_AUTHENTICATION_TOKEN']` is counted

### Requirement: No workflow uses pull_request_target, secrets: inherit or toJSON(secrets)

No file under `.github/workflows` SHALL have a `pull_request_target` trigger, a
job-level `secrets: inherit`, the expression `toJSON(secrets)`, or the bracket
form `secrets[` with any key, spacing or letter case.

#### Scenario: No workflow uses a forbidden form

- **WHEN** every `.github/workflows/*.yml` is parsed and read as text
- **THEN** none has `pull_request_target` as a trigger, as a string, a list entry or a mapping key, none has a job with `secrets` equal to `inherit`, no text matches `toJSON(secrets)` in any letter case or spacing, and no text matches `secrets` followed by optional spaces and `[` in any letter case

#### Scenario: The check catches each form

- **WHEN** the same check runs on four fixture workflows, one with a `pull_request_target` trigger in list form, one with a job that has `secrets: inherit`, one with `${{ toJson( secrets ) }}` in a step `env`, and one with `${{ SECRETS [ 'Any_Key' ] }}` in a step `env`
- **THEN** it reports each of the four, and it reports nothing for a fixture workflow that uses `pull_request` and a single named secret with the dot form

### Requirement: infracost.yml lists exactly the stage and prod projects

`infracost.yml` at the repository root SHALL have `version: "0.3"` and exactly
two projects, in this order: `greeter-http-stage` and `greeter-http-prod`. Each
SHALL have `path: infra/terraform/greeter-http`, `type: terraform` and
`terraform.var_files` holding only its own tfvars file, `stage.tfvars` and
`prod.tfvars`. No other file SHALL configure Infracost, so nothing else in the
repository is costed.

#### Scenario: The file lists the two projects

- **WHEN** `infracost.yml` is parsed
- **THEN** its top-level keys are exactly `version` and `projects`, `version` is the string `0.3`, `projects` has exactly two entries, the first with `name` `greeter-http-stage` and `terraform.var_files` equal to `["stage.tfvars"]`, the second with `name` `greeter-http-prod` and `terraform.var_files` equal to `["prod.tfvars"]`, and both have `path` `infra/terraform/greeter-http` and `type` `terraform`

#### Scenario: Nested keys are spelled as Infracost reads them

- **WHEN** the check of `infracost.yml` runs on the file and on fixtures that spell the nested block `terrafrom`, the key `var_file`, or the key `terraform_var_files`
- **THEN** it accepts the file, and it rejects each fixture, because version 0.3 ignores a misspelled nested key without an error, and each project has only the keys `name`, `path`, `type` and `terraform`, and `terraform` has only `var_files`

#### Scenario: Nothing else is costed

- **WHEN** the repository root and `infracost.yml` are read
- **THEN** each tfvars file named in `var_files` exists in `infra/terraform/greeter-http/`, no file is named `infracost.yml.tmpl`, `infracost.yaml` or `infracost.yaml.tmpl` at the root, and the text `infra/terraform/shared` does not occur in `infracost.yml`

### Requirement: Every action in cost.yml is pinned and the Infracost pins are exact

Every `uses:` in `cost.yml` SHALL be pinned to a 40-character commit SHA with an
exact `vX.Y.Z` comment. The diff step SHALL use
`infracost/actions/diff@57439dfedd082925ec2ea437469312b772518f17` with the
comment `# v5.0.2` and the `version` input
`sha256:ee7fa104b8e611ee7950bff2b933b41f9a142f75e1cb72d5f521cc96be3de967`, the
values `greeter-infra-modules` uses. The checkout SHA SHALL be the one `plan.yml`
uses.

#### Scenario: check-action-pins passes on cost.yml

- **WHEN** `bin/check-action-pins .github/workflows/cost.yml` runs
- **THEN** it exits 0 with no output, the `uses:` values are only `actions/checkout` and `infracost/actions/diff`, and each `actions/checkout` has the same SHA as the `actions/checkout` of `.github/workflows/plan.yml`

#### Scenario: The action SHA and the image digest are exact

- **WHEN** the diff step of `cost.yml` and the text of its `uses:` line are read
- **THEN** `uses` is exactly `infracost/actions/diff@57439dfedd082925ec2ea437469312b772518f17`, the comment on that line is `# v5.0.2`, and `with.version` is exactly `sha256:ee7fa104b8e611ee7950bff2b933b41f9a142f75e1cb72d5f521cc96be3de967`

#### Scenario: A moved pin fails the check

- **WHEN** the same check runs on fixture steps that use `infracost/actions/diff@v5.0.2`, the same action at another 40-character SHA, the same SHA with another digest, and the same SHA with no `version` input
- **THEN** it rejects each fixture and names the expected SHA or the expected digest, because `bin/check-action-pins` reads only `uses:` and cannot see a digest

### Requirement: The runbook turns on cost on pull request

`docs/runbooks/adopt-terraform.md` SHALL have a section "Cost on pull request"
with numbered user steps, each with a `Check:` line and an `If it fails:` line:
create a CLI v2 token named `greeter-http-ci` in Infracost Cloud and set the
secret with `gh secret set INFRACOST_CLI_AUTHENTICATION_TOKEN --repo greeterhq/greeter-http`;
open a test pull request and read the Infracost comment; revoke and rotate the
token.

#### Scenario: The steps are in order

- **WHEN** the section "Cost on pull request" is read
- **THEN** it has exactly three numbered steps, in this order: the first names `Organization settings`, `CLI tokens` and `Create CLI v2 tokens`, the token name `greeter-http-ci` and the command `gh secret set INFRACOST_CLI_AUTHENTICATION_TOKEN --repo greeterhq/greeter-http`, and its Check line uses `gh secret list --repo greeterhq/greeter-http`; the second opens a test pull request that changes only a comment line in `infra/terraform/greeter-http/main.tf` and reads the Infracost comment, with a project each for `greeter-http-stage` and `greeter-http-prod`; the third revokes the token in Infracost Cloud, creates a new one with the same name, sets the secret again and re-runs the check

#### Scenario: Each step has a check and a recovery

- **WHEN** each numbered step of the section is read
- **THEN** it has a line that starts with `Check:` and a line that starts with `If it fails:`

#### Scenario: The token never appears in the section

- **WHEN** the section is read
- **THEN** no `gh secret set` command has `--body` or `-b`, the section says that `gh` asks for the value and that it is pasted at the prompt, and no text matches `ico-` or a run of 32 or more letters and digits

#### Scenario: The section says which changes need review

- **WHEN** the section is read
- **THEN** it says that a branch of this repository can change `.github/workflows/cost.yml` and read the token, that the token is a revocable CLI v2 token, and that a reviewer must read any change under `.github/workflows/`, to `infracost.yml` and under `infra/terraform/` before approving it, because Infracost evaluates the head's Terraform in a container that holds the token
- **AND** it tells the user to read `gh api repos/greeterhq/greeter-http/actions/permissions/workflow` and to expect `can_approve_pull_request_reviews` `false` and `default_workflow_permissions` `read`, because the job's `GITHUB_TOKEN` has `pull-requests: write`
