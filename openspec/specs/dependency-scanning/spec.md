# dependency-scanning Specification

## Purpose
Keeps greeter-http's gems and CI actions free of known advisories and moving references. CI fails on a gem advisory, the release dispatch is sent only after a passing Security Test, every GitHub Action is pinned to a commit, and Dependabot proposes updates for gems and actions.

## Requirements

### Requirement: CI fails on a known advisory
A CI job named "Security Test" SHALL run `bin/security-scan` with `STRICT=1`, which runs `bundle exec bundle-audit update` and then `bundle exec bundle-audit check` against the committed `Gemfile.lock`, and checkov. It SHALL run no cfn-lint. It SHALL fail when any gem in that lockfile has a known advisory, and the output SHALL name the gem, its version and the advisory. The job SHALL have no bypass.

#### Scenario: Advisory in the lockfile fails and is named
- **WHEN** bundler-audit checks a fixture `Gemfile.lock` that pins a gem version covered by an advisory in a fixture advisory database, with no network
- **THEN** it exits non-zero and its output names that gem, its version and the advisory id
- Maps to: `spec/security/advisory_scan_spec.rb`

#### Scenario: Security Test job audits the committed lockfile with no bypass
- **WHEN** `.github/workflows/ci.yml`, `bin/security-scan` and `git ls-files` are read
- **THEN** `Gemfile.lock` is tracked and `.bundler-audit.yml` is not, the job named "Security Test" runs `./bin/security-scan` with `STRICT` set to `"1"` and runs no `bundle update` or `bundle lock`, `bin/security-scan` runs `bundle exec bundle-audit update` before `bundle exec bundle-audit check`, neither file has `--ignore`, the job sets no `continue-on-error` on itself or any step, has no `if:`, and has no `${{` expression in any `run:` step, and neither the job nor `bin/security-scan` names `cfn-lint`
- Maps to: `spec/workflows/security_ci_spec.rb`

### Requirement: The release dispatch follows a passing Security Test
`ci.yml` SHALL send the `deploy-release` dispatch only from the `release` job, as that job's last step. The `release` job SHALL run only for a pushed `v*` tag and SHALL need `Security Test`, so a failed `Security Test` sends no dispatch. `cd.yml` SHALL start only from that dispatch.

#### Scenario: Only the release job sends the dispatch, and it needs Security Test
- **WHEN** `.github/workflows/ci.yml` and `.github/workflows/cd.yml` are parsed
- **THEN** exactly one step in all workflows sends `event_type=deploy-release`, it is the last step of the `release` job, that job's `if` is `startsWith(github.ref, 'refs/tags/v')`, its `needs` include the job named "Security Test", and `cd.yml` triggers only on `repository_dispatch` with type `deploy-release`
- Maps to: `spec/workflows/security_ci_spec.rb`

### Requirement: Dependabot opens update PRs for bundler and GitHub Actions
`.github/dependabot.yml` SHALL configure the `bundler` and `github-actions` ecosystems so Dependabot opens update pull requests for both, weekly, with minor and patch updates grouped and the label `dependencies`. The `github-actions` entry SHALL ignore `greeterhq/greeter-acceptance*`, whose suite tag the owner changes by hand together with `acceptance_ref`.

#### Scenario: Both ecosystems update weekly
- **WHEN** `.github/dependabot.yml` is parsed
- **THEN** it is `version: 2` and has exactly the ecosystems `bundler` and `github-actions`, each for directory `/` with `schedule.interval` `weekly`
- Maps to: `spec/workflows/dependabot_config_spec.rb`

#### Scenario: Minor and patch updates are grouped and labelled
- **WHEN** `.github/dependabot.yml` is parsed
- **THEN** each ecosystem has a group whose `update-types` are exactly `minor` and `patch`, and the label `dependencies`
- Maps to: `spec/workflows/dependabot_config_spec.rb`

#### Scenario: Dependabot leaves the acceptance suite to the owner
- **WHEN** `.github/dependabot.yml` is parsed
- **THEN** the `github-actions` entry has an `ignore` item with `dependency-name` `greeterhq/greeter-acceptance*`, and the `bundler` entry has no ignore for it
- Maps to: `spec/workflows/dependabot_config_spec.rb`

### Requirement: A failed advisory database update is reported
When `bundle exec bundle-audit update` fails, `bin/security-scan` SHALL say so. With `STRICT=1` it SHALL print `FAIL: advisory DB update failed`, count a failure and exit 1. Without `STRICT=1` it SHALL print `WARN: advisory DB update failed; results may be stale` and continue. In both cases `bundle-audit check` still runs.

#### Scenario: Update failure under STRICT fails the scan
- **WHEN** `bin/security-scan` runs with `STRICT=1` and `bundle exec bundle-audit update` exits non-zero, while `bundle-audit check` and checkov pass
- **THEN** the output contains `FAIL: advisory DB update failed`, does not contain `WARN: advisory DB update failed`, and the script exits 1

#### Scenario: Update failure without STRICT warns and continues
- **WHEN** `bin/security-scan` runs without `STRICT` and `bundle exec bundle-audit update` exits non-zero, while `bundle-audit check` and checkov pass
- **THEN** the output contains `WARN: advisory DB update failed; results may be stale`, does not contain `FAIL: advisory DB update failed`, `bundle-audit check` still runs, and the script exits 0

### Requirement: Every action is pinned to a commit SHA with no exceptions
Every `uses:` in `.github/workflows/*.yml` SHALL reference a full 40-character commit SHA followed by an exact `vX.Y.Z` tag in a comment, with no exception for an action that publishes only major tags, and the `lint` job SHALL fail when an action is referenced by tag only. Reusable workflows from `greeterhq/greeter-acceptance` are excluded from the SHA rule and SHALL stay on a suite tag `vX.Y.Z`.

#### Scenario: Tag-only action fails the pin check
- **WHEN** the pin check runs on a fixture workflow with `uses: actions/checkout@v5`
- **THEN** it exits non-zero and names the file, the line and the action
- Maps to: `spec/bin/check_action_pins_spec.rb`

#### Scenario: SHA without an exact tag comment fails the pin check
- **WHEN** the pin check runs on a fixture workflow whose action is pinned to a 40-character SHA but has no `# vX.Y.Z` comment, only a major tag comment such as `# v2`, or a SHA shorter than 40 characters
- **THEN** it exits non-zero and names the file, the line and the action, with the reason "SHA has no exact vX.Y.Z tag comment" for the major tag comment
- Maps to: `spec/bin/check_action_pins_spec.rb`

#### Scenario: Acceptance reusable workflows stay on a suite tag
- **WHEN** the pin check runs on fixture workflows that call a `greeterhq/greeter-acceptance` reusable workflow at `@v1.2.3`, at `@main`, and at a SHA
- **THEN** only the `@v1.2.3` one is accepted, and the other two are reported with file, line and action
- Maps to: `spec/bin/check_action_pins_spec.rb`

#### Scenario: Workflows in this repo pin every action
- **WHEN** the pin check runs on every file in `.github/workflows/`
- **THEN** it reports no problem, which includes `ci.yml`, `cd.yml`, `smoke-prod.yml` and `slo-report.yml`
- Maps to: `spec/workflows/security_ci_spec.rb`

#### Scenario: Lint job installs and runs pinact
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the `lint` job uses `actions/setup-go` with `go-version: stable`, then runs `go install github.com/suzuki-shunsuke/pinact/v5/cmd/pinact@v5.0.2` and appends `$(go env GOPATH)/bin` to `$GITHUB_PATH`, then runs `pinact run --fix=false --no-api -e '^greeterhq/greeter-acceptance/'`, in that order
- Maps to: `spec/workflows/security_ci_spec.rb`

### Requirement: CI starts a pinned DynamoDB Local image from one of two registries

The `Functional Test` job SHALL start DynamoDB Local 3.3.2 with the digest `sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`, downloaded from `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local` or, only if that fails, from `amazon/dynamodb-local` on Docker Hub. If both fail, the step SHALL fail and start no container. The two `README.md` commands SHALL use the public ECR image. No workflow file and no line of `README.md` SHALL name another DynamoDB Local image.

#### Scenario: The public ECR image is used when it downloads

- **WHEN** the run script of the DynamoDB Local step of the `Functional Test` job is run with `bash -e`, with stubs for `docker`, `timeout`, `curl` and `sleep`, and the download of `public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86` succeeds
- **THEN** the step exits 0, the `docker` calls are exactly `pull --quiet <public ECR reference>`, then `run --rm -d --name ddb-local -p 8000:8000 <public ECR reference> -jar DynamoDBLocal.jar -inMemory -sharedDb`, and nothing names Docker Hub

#### Scenario: Docker Hub is used when the public ECR download fails

- **WHEN** the same script is run and the first download fails, by a non-zero exit of `docker pull` or by a timeout
- **THEN** the step exits 0, prints one `::warning::` line that names the public ECR image, and the `docker` calls are exactly a pull of the public ECR reference (none when the timeout stub ended it), `pull --quiet amazon/dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`, then one `docker run` with the Docker Hub reference and the same other arguments

#### Scenario: The step fails when neither registry gives the image

- **WHEN** the same script is run and both downloads fail
- **THEN** the step exits with a non-zero status, prints one `::warning::` line for each image and exactly one `::error::` line, and the only `docker` calls are the two pulls, so `docker run` is never called

#### Scenario: The README uses the public ECR image and nothing names another image

- **WHEN** `README.md` and every file in `.github/workflows/` are read
- **THEN** each of the two `docker run` commands of `README.md` names the public ECR image with the same other arguments as the CI job, every occurrence of `dynamodb-local` in `README.md` is inside that reference, and every occurrence in `.github/workflows/` is inside the public ECR reference or the Docker Hub reference of this requirement, so no other image and no unpinned tag appears

### Requirement: The greeter-core API description names the locked version

`vendor/greeter-core-api.md` SHALL name exactly one greeter-core version, the one `Gemfile.lock` resolves, and no other greeter-core version. Every `Greeter::Core` constant it documents SHALL exist in the installed gem. A Dependabot pull request that raises greeter-core fails this check until the file is refreshed.

#### Scenario: The versions in the file equal the lockfile version

- **WHEN** `vendor/greeter-core-api.md` and the `greeter-core (<version>)` line of the `specs:` section of `Gemfile.lock` are read
- **THEN** every version of the form `X.Y.Z` in the file equals the lockfile version, and the title line and the "Generated from the installed gem source" sentence each name it

#### Scenario: A fixture text with an older version is reported

- **WHEN** the check reads a fixture text that is the file with its versions replaced by an older version, and the lockfile version
- **THEN** it reports a mismatch that names the older version and the lockfile version, and it reports none for the same text with the lockfile version

#### Scenario: Every documented constant exists in the installed gem

- **WHEN** each `### ` heading of `vendor/greeter-core-api.md` that names a constant under `Greeter::Core` is looked up in the loaded gem
- **THEN** every such constant is defined, the headings include `Greeter::Core::VERSION`, and `Greeter::Core::VERSION` is a String equal to the lockfile version
