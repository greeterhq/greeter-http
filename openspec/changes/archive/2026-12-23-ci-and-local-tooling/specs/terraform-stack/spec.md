## ADDED Requirements

### Requirement: Terraform checks keep their data outside the roots

`bin/tf-check` SHALL set `TF_DATA_DIR` to the absolute path `<repo>/tmp/tf-check/<root>` for every `terraform` and `tflint` call for a root, where `<repo>` holds the script, and SHALL replace a `TF_DATA_DIR` from the caller. It SHALL exit 1 before it runs any tool when that directory resolves inside `infra/terraform`. `.gitignore` SHALL ignore `tmp/tf-check`.

#### Scenario: Each terraform and tflint call has its root's data directory

- **WHEN** `bin/tf-check` runs with stubbed tools that all succeed
- **THEN** every `terraform` and `tflint` call for `infra/terraform/greeter-http` saw `TF_DATA_DIR` equal to `<repo>/tmp/tf-check/greeter-http`, and every one for `infra/terraform/shared` saw `<repo>/tmp/tf-check/shared`

#### Scenario: A TF_DATA_DIR from the caller is replaced

- **WHEN** `bin/tf-check` runs with `TF_DATA_DIR` set to another directory in its environment and with stubbed tools that all succeed
- **THEN** no `terraform` or `tflint` call saw that directory, and each saw its own root's directory under `<repo>/tmp/tf-check/`

#### Scenario: A data directory that resolves inside a root is refused

- **WHEN** `bin/tf-check` runs from a copy of the repository in which `tmp/tf-check/greeter-http` is a symbolic link to `infra/terraform/greeter-http/.terraform`
- **THEN** it exits 1, stderr is exactly `tf-check: greeter-http data directory is inside infra/terraform`, and no tool ran

#### Scenario: The check data directories are ignored by git

- **WHEN** `git check-ignore` is asked about `tmp/tf-check/greeter-http/providers/x` and `tmp/tf-check/shared/modules/modules.json`
- **THEN** it reports both as ignored
