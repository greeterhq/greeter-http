# terraform-cutover Specification

## Purpose
Defines the tools and documents used to move one greeter-http environment from
its SAM stack to Terraform: a gate on the plan, a Lambda package built from the
release artifact, a check that no data was lost, a watch on availability, and
the ADR and runbook that describe the cutover.

## Requirements

### Requirement: The plan gate allows only imports and two known updates

`bin/tf-plan-check <plan.json>` SHALL read `terraform show -json` output, print
`plan-check: import N, add A, change M, destroy D` and exit 0 only when A and D
are 0, no resource is replaced, and every update is on its allow-list: the
Lambda function's code, the canary's zip and the import-only values the
scenarios give, each with its exact before and after value. It SHALL name
every other change and the attributes it touches.

#### Scenario: An import-only plan passes

- **WHEN** the plan imports 33 resources and changes nothing
- **THEN** it prints `plan-check: import 33, add 0, change 0, destroy 0` and exits 0

#### Scenario: The two allowed updates pass

- **WHEN** the plan imports 33 resources and updates only the Lambda function's `source_code_hash` and `filename` and the canary's `zip_file`
- **THEN** it prints `plan-check: import 33, add 0, change 2, destroy 0` and exits 0

#### Scenario: Import-only arguments at their configured values pass

- **WHEN** the plan updates the Lambda function's `publish` from null to false, and the canary's `delete_lambda` from null to false and `start_canary` from null to true, with the allowed code and zip updates
- **THEN** it exits 0

#### Scenario: The canary base URL restored from the API endpoint passes

- **WHEN** the canary's `run_config` differs only in `environment_variables`, from `{}` to exactly `{"GREETER_BASE_URL" = X}`, where X is the `before.api_endpoint` of the plan's `aws_apigatewayv2_api`
- **THEN** it exits 0

#### Scenario: The SAM API version cleared from 1.0 passes

- **WHEN** the plan updates the `aws_apigatewayv2_api` `version` from `"1.0"` to null and nothing else
- **THEN** it exits 0

#### Scenario: Other values of the allowed attributes fail

- **WHEN** `publish` becomes true, `delete_lambda` becomes true, `start_canary` becomes false, `GREETER_BASE_URL` is a different URL, a second environment variable is added, `run_config` also changes `timeout_in_seconds`, or `version` goes from `"1.0"` to `"2.0"` or from `"2.0"` to null
- **THEN** each plan exits 1 and names the resource address and the attribute

#### Scenario: A create fails and is named

- **WHEN** the plan creates a resource
- **THEN** it exits 1 and names the resource address and the action `create`

#### Scenario: A destroy fails and is named

- **WHEN** the plan deletes a resource
- **THEN** it exits 1 and names the resource address and the action `delete`

#### Scenario: A replacement fails even for an imported resource

- **WHEN** the plan imports a resource and replaces it
- **THEN** it exits 1 and names the resource address, the action `replace` and the attributes that force it

#### Scenario: Any other update fails and names its attributes

- **WHEN** the plan updates the Lambda function's `memory_size` and the canary's `run_config`
- **THEN** it exits 1 and names each resource address with the attributes it changes

#### Scenario: Gate output holds no attribute values

- **WHEN** the plan updates the Lambda function's environment variables and the topic subscription's `endpoint`, with values marked in `after_sensitive`
- **THEN** it exits 1 naming the addresses and the attribute names, and neither stdout nor stderr contains any `before` or `after` value from the plan

#### Scenario: The planned package hash is printed

- **WHEN** the plan updates the Lambda function's `source_code_hash`
- **THEN** it prints `plan-check: lambda source_code_hash <value>` with the planned value, so the operator can compare it with the hash printed by `bin/package-lambda`

#### Scenario: Unreadable plan input fails

- **WHEN** the file is missing, is not JSON or has no `resource_changes`
- **THEN** it exits 2 with one line naming the problem and prints no summary

### Requirement: The Lambda package is built from the release artifact

The root SHALL take the package path as variable `lambda_zip` and compute `source_code_hash` from that file. `bin/package-lambda <tag> <out.zip>` SHALL download `greeter-http-<tag>.zip` and its `.sha256` with `gh` when the release has them, else the `.tar.gz` and its `.sha256`, verify the checksum, and write `out.zip`: the zip unchanged, or the tarball's function directory zipped. It SHALL never build. A failure SHALL print one `Error: package-lambda: <message>` stderr line, exit 1.

#### Scenario: The root hashes the given package

- **WHEN** the root's `.tf` files are read
- **THEN** the function's `filename` is `var.lambda_zip` and its `source_code_hash` is `filebase64sha256(var.lambda_zip)`

#### Scenario: A verified release becomes the function zip

- **WHEN** `bin/package-lambda v0.5.32 out.zip` runs with a stubbed `gh` whose release has only a tarball and a matching checksum
- **THEN** `gh release download` was called for `greeter-http-v0.5.32.tar.gz` and its `.sha256`, and `out.zip` holds exactly the files of the tarball's `greeter-http-v0.5.32/.aws-sam/build/GreeterFunction/` at its root

#### Scenario: A zip release is used unchanged

- **WHEN** `bin/package-lambda v0.5.33 out.zip` runs with a stubbed `gh` whose release has `greeter-http-v0.5.33.zip`, a matching `.sha256` and no tarball
- **THEN** `gh release download` was called for the zip and its `.sha256` only, and `out.zip` is byte for byte the release's zip

#### Scenario: The package hash is printed

- **WHEN** `bin/package-lambda` writes `out.zip`
- **THEN** it prints `package-lambda: <out.zip> source_code_hash <base64 SHA-256>`, the same value `filebase64sha256` gives for that file

#### Scenario: A checksum mismatch stops packaging

- **WHEN** the downloaded zip or tarball does not match its `.sha256`
- **THEN** it exits non-zero naming the checksum failure and does not write `out.zip`

#### Scenario: A tarball without the built function stops packaging

- **WHEN** the tarball has no `greeter-http-<tag>/.aws-sam/build/GreeterFunction/` directory
- **THEN** it exits non-zero naming the missing directory, does not write `out.zip`, and runs no `bundle`, `sam` or other build command

#### Scenario: A release with neither form stops packaging

- **WHEN** the release has neither `greeter-http-<tag>.zip` nor `greeter-http-<tag>.tar.gz`
- **THEN** it exits non-zero naming both missing assets and does not write `out.zip`

#### Scenario: A malformed tag is rejected

- **WHEN** the tag is not of the form `v<major>.<minor>.<patch>`
- **THEN** it exits non-zero before calling `gh`

#### Scenario: A failure prints one Error line

- **WHEN** `bin/package-lambda` fails on a malformed tag, a checksum mismatch or a release with neither asset
- **THEN** it exits 1, stderr is exactly one line starting `Error: package-lambda: ` followed by the message, and stdout is empty

### Requirement: A data check compares the table before and after cutover

`bin/data-snapshot <table> <out.json>` SHALL record the counter item count from
a paginated Scan with `Select: COUNT` filtered to `SK = COUNTER`, and the counts
of up to 20 counter items whose keys do not start with `synthetic#`.
`bin/data-compare <before> <after>` SHALL exit 0 only when the counter item count
did not drop and every sampled guest's count is unchanged, and print each
difference.

#### Scenario: The item count covers every page

- **WHEN** `bin/data-snapshot` runs against a stubbed DynamoDB client that returns three Scan pages
- **THEN** every request uses `Select: COUNT`, each `LastEvaluatedKey` is passed as `ExclusiveStartKey`, and the recorded counter item count is the sum of the three pages

#### Scenario: Only real counter items are sampled

- **WHEN** the table holds 30 real counter items, synthetic counter items and dedupe items
- **THEN** the snapshot records exactly 20 counter items, none synthetic and none dedupe, the same 20 on every run, and each guest is stored only as the SHA-256 of its key

#### Scenario: Unchanged data passes

- **WHEN** the after snapshot has a counter item count equal to or greater than the before snapshot and the same counts for every sampled guest
- **THEN** `bin/data-compare` exits 0

#### Scenario: A dropped item count fails

- **WHEN** the after counter item count is lower than the before counter item count
- **THEN** `bin/data-compare` exits 1 and prints both counts

#### Scenario: A changed or missing guest count fails

- **WHEN** a sampled guest's count differs in the after snapshot, or the guest is not in it
- **THEN** `bin/data-compare` exits 1 and prints one line per difference naming the guest hash and both counts

### Requirement: An availability watch records the service during cutover

`bin/availability-watch <base-url> <max-seconds> <out.txt>` SHALL send a
malformed `POST /greetings` every 5 seconds, record each status and
`x-greeter-version` with a UTC time, and on Ctrl-C or timeout print
`availability: <ok> ok, <failed> failed, longest gap <s>s`. A response SHALL
be ok only when it is 400 with `x-greeter-version`.

#### Scenario: Each probe is a synthetic malformed request

- **WHEN** the watch sends a probe
- **THEN** the request is `POST <base-url>/greetings` with a body that is not valid JSON, an `Idempotency-Key` and `X-Greeter-Synthetic: true`

#### Scenario: Each probe is recorded

- **WHEN** probes return 400 with `x-greeter-version: 0.5.32`, a 503 and a connection error
- **THEN** `out.txt` has one line per probe with an ISO 8601 UTC time, the status (or `error`) and the version (or `-`), and the first is ok while the other two are failed

#### Scenario: A hostile version header is not written raw

- **WHEN** a probe returns 400 with an `x-greeter-version` that contains a control character, a newline or more than 32 characters, or is not of the form `<digits>.<digits>.<digits>`
- **THEN** the line in `out.txt` records the version as `invalid`, the probe is counted as failed, and no byte of the header value is written to `out.txt` or the terminal

#### Scenario: A 400 without the version header is not ok

- **WHEN** a probe returns 400 with no `x-greeter-version`
- **THEN** it is counted as failed

#### Scenario: The summary is printed at timeout

- **WHEN** `max-seconds` elapses
- **THEN** it prints `availability: <ok> ok, <failed> failed, longest gap <s>s` and exits 0, where the longest gap is the longest time with no ok response

#### Scenario: The summary is printed on Ctrl-C

- **WHEN** the watch receives SIGINT
- **THEN** it stops probing, prints the same summary line and exits 0

#### Scenario: A base URL that is not https is rejected

- **WHEN** the base URL does not start with `https://`
- **THEN** it exits non-zero before sending any request

### Requirement: The decision and the cutover are documented

`docs/adr/0004-terraform-replaces-sam.md` SHALL record the decision, the state
bucket created with the AWS CLI, adoption by import instead of recreation, and
the two allowed updates. `docs/runbooks/adopt-terraform.md` SHALL give the
cutover order per environment, the check after each step, and how to stop and
recover at each step.

#### Scenario: The ADR records the decision

- **WHEN** the ADR is read
- **THEN** it has the sections Status, Context, Decision and Consequences, and names the state bucket `greeterhq-tfstate-757721680185-eu-west-2` as created with the AWS CLI, import instead of recreation, and the two allowed updates

#### Scenario: Every runbook step has a check and a recovery

- **WHEN** the runbook is read
- **THEN** it has one section per environment, stage before prod, and every numbered step in them has a "Check" line and a "If it fails" line

#### Scenario: The runbook checks the state bucket before first use

- **WHEN** the runbook is read
- **THEN** a step before the first `terraform init` checks that the state bucket has versioning `Enabled`, all four public access block settings `true`, default encryption, and a bucket policy that denies requests without TLS, and stops if any is missing

#### Scenario: Cutover files stay out of git and are removed

- **WHEN** the runbook is read
- **THEN** every plan file, plan JSON, Lambda zip, data snapshot and watch log it names is under `tmp/`, and a final step per environment removes the plan files and plan JSON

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

### Requirement: The availability watch accepts at most 3600 seconds

`bin/availability-watch` SHALL accept `max-seconds` only as a whole number from 1 to 3600, given as an Integer or as a string of at most four digits after any leading zeros, with no sign, space, newline or other character. For any other value it SHALL print `availability-watch: base URL must be https:// and max-seconds a whole number from 1 to 3600`, return 2, send no probe and create no output file.

#### Scenario: 3600 is accepted

- **WHEN** the watch runs with `max-seconds` 3600, `"3600"` and `"0003600"`, and with `"0100"`
- **THEN** each of the first three sends its probes, writes the output file and returns 0, and `"0100"` runs for 100 seconds, read as decimal

#### Scenario: Each invalid value is refused with no probe and no output file

- **WHEN** the watch runs with `max-seconds` `0`, `"00"`, `-5`, `"+5"`, `" 5"`, `"5 "`, `"5\n"`, `3601`, `7200`, `"10000"`, `"3600abc"`, `"1e3"`, `"0x10"`, `"1_0"`, `""`, `5.0`, `3600.0`, `nil`, `true`, `10**30` or a string of 400 nines
- **THEN** it prints the fixed message, returns 2, sends no probe and creates no output file
