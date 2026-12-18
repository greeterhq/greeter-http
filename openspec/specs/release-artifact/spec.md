# release-artifact Specification

## Purpose
The Lambda package that the CI release job builds and publishes for every `v*`
tag, and that CD and the Terraform root deploy unchanged.

## Requirements

### Requirement: The release job builds the Lambda zip without SAM

The CI `release` job SHALL build `greeter-http-<tag>.zip` without SAM: at its
root `lambda_function.rb`, `lib/`, `collector.yaml`, `Gemfile`, `Gemfile.lock`,
`.bundle/config` and the production gems, vendored on the Linux runner under
`vendor/bundle/ruby/3.3.0`. It SHALL write its `.sha256`, create the release as
a draft, attach the zip, its `.sha256` and the `openapi.yaml` pair, and only
then publish it. It SHALL NOT publish a SAM tarball.

#### Scenario: The zip is built with Bundler, not SAM

- **WHEN** the `release` job of `.github/workflows/ci.yml` is read
- **THEN** no step uses `aws-actions/setup-sam` or runs `sam`, and one step installs the bundle in a staging directory with `deployment` true, `without` `development:test` and `path` `vendor/bundle`, after every `bundle exec` step

#### Scenario: The zip holds only the function

- **WHEN** the step that writes the zip is read
- **THEN** it copies exactly `lambda_function.rb`, `lib/`, `collector.yaml`, `Gemfile` and `Gemfile.lock` into the staging directory, keeps the staging directory's `.bundle/config`, zips that directory's contents so `lambda_function.rb` is at the zip's root, and writes `greeter-http-<tag>.zip.sha256` with `sha256sum`

#### Scenario: The built zip is checked before upload

- **WHEN** the `release` job is read
- **THEN** a step after the zip step and before the release step unzips the zip into a new directory and fails unless `lambda_function.rb`, `lib/`, `collector.yaml`, `.bundle/config` and `vendor/bundle/ruby/3.3.0` exist in it

#### Scenario: The release uploads the zip and no tarball

- **WHEN** the release step of the `release` job is read
- **THEN** the files it attaches are exactly `greeter-http-<tag>.zip`, `greeter-http-<tag>.zip.sha256`, `openapi.yaml` and `openapi.yaml.sha256` under `dist/`, and its notes do not mention `sam`

#### Scenario: The release is published only after its assets are attached

- **WHEN** the release step of the `release` job is read
- **THEN** it runs `gh release create` for the tag, taken from `env:`, with `--verify-tag` and the four files, so the release is a draft until every file is attached, and no step uses `softprops/action-gh-release`

#### Scenario: The release is dispatched only after it is published

- **WHEN** the `release` job is read
- **THEN** its last step sends the `deploy-release` dispatch, after the release step, and no step before the release step sends it
