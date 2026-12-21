## ADDED Requirements

### Requirement: bin/tf-check verifies the plan policies

`bin/tf-check` SHALL run `conftest verify --policy policy/plan`, using the
`conftest` on `PATH`, before the Terraform checks, and fail with a fixed message
that names `brew install conftest` when conftest is missing. The `Terraform` CI
job SHALL run `bin/install-conftest` before `bin/tf-check` and before
`rspec --tag terraform`, so the verify runs there too, without AWS credentials.

#### Scenario: The verify runs first with the AWS variables removed

- **WHEN** `bin/tf-check` runs with a fake `conftest` on `PATH` that logs its arguments and its `AWS_*` variables, and with fake `terraform`, `tflint` and `checkov` that succeed
- **THEN** the first tool that runs is `conftest`, with the arguments `verify --policy` and the absolute path of `policy/plan` and no others, it sees no `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` or `AWS_PROFILE`, stdout has the line `tf-check: policy verify` before the first `tf-check: greeter-http fmt` line, and the script exits 0

#### Scenario: A missing conftest fails with a fixed message

- **WHEN** `bin/tf-check` runs with a `PATH` that has no `conftest`
- **THEN** it exits 1, stderr is exactly `tf-check: conftest is not installed; run: brew install conftest`, and no `terraform`, `tflint` or `checkov` ran

#### Scenario: A failed verify stops the checks

- **WHEN** the fake `conftest verify` exits 1
- **THEN** `bin/tf-check` exits 1, stderr is exactly `tf-check: policy verify failed`, and no `terraform`, `tflint` or `checkov` ran

#### Scenario: The CI job installs conftest before it runs the checks and the tagged specs

- **WHEN** the job named `Terraform` in `.github/workflows/ci.yml` is read
- **THEN** its step `Install conftest`, whose `run` body is exactly `bin/install-conftest` with no `uses`, `env` or `${{`, comes before the step that runs `bin/tf-check` and before the step that runs `rspec --tag terraform`, the job still has `permissions` `contents: read` only, no `id-token`, no AWS credentials action, no secret and no environment, and every `uses:` is still pinned to a 40-character commit SHA

### Requirement: bin/tf-check rejects forbidden Rego builtins

`bin/tf-check` SHALL fail when any file under `policy/` uses `http.send`,
`opa.runtime`, `net.lookup_ip_addr`, `trace` or `print`, found as text, comments
included, and SHALL name the file and the builtin on stderr.

#### Scenario: Each forbidden builtin fails the check

- **WHEN** `bin/tf-check` runs from a copy of the repository whose `policy/plan/x.rego`, in separate runs, calls `http.send({})`, reads `opa.runtime()`, calls `net.lookup_ip_addr("example.com")` calls `trace("m")` and calls `print("m")`, and in another run has the call in `policy/plan/lib/x_test.rego` and in another has it in a comment
- **THEN** each run exits 1, stderr is exactly `tf-check: policy/plan/<file> uses <builtin>`, with the path relative to the repository root and the builtin as spelled above, and none of `conftest`, `terraform`, `tflint` and `checkov` ran

#### Scenario: Whitespace does not hide a builtin

- **WHEN** a policy file holds `http . send(` or `opa.runtime ()` or `trace (` or `print (`
- **THEN** the run exits 1 naming the builtin

#### Scenario: Other text passes

- **WHEN** the policy files hold the words `traceable`, `stacktrace`, `data.trace` and `my_http_send`, the calls `sprintf("%s", [1])`, `printable(x)`, `my_print(x)` and `data.lib.print(x)`, and the policies of `policy/plan/`
- **THEN** the scan finds no forbidden builtin and the run continues to the Terraform checks
