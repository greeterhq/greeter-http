## MODIFIED Requirements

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
