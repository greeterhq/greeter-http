# Spec Delta

## MODIFIED Requirements

### Requirement: Every response of the composed app matches openapi.yaml
Test support SHALL validate every response that `GreeterHttp::App.build`
produces in RSpec and Cucumber against `openapi.yaml`, and SHALL raise when a
response does not match, naming the operation and the status. Responses to
requests that match no described operation are not validated.

#### Scenario: Described responses pass
- **WHEN** the composed app answers requests that produce `201`, `200`, `400`, `409`, `413`, `422`, `500` and `503` on `POST /greetings`
- **THEN** no validation error is raised and the response reaches the caller unchanged

#### Scenario: An undocumented status fails and is named
- **WHEN** the wrapped app returns status `418` for `POST /greetings`
- **THEN** rspec fails with a message naming the operation `POST /greetings` and the status `418`

#### Scenario: A field mismatch fails and is named
- **WHEN** the wrapped app returns `201` for `POST /greetings` with an extra body field, a missing `count`, or a `count` that is a string
- **THEN** rspec fails with a message naming the operation `POST /greetings` and the status `201`

#### Scenario: A missing version header fails and is named
- **WHEN** the wrapped app returns `200` for `POST /greetings` without `X-Greeter-Core-Version`
- **THEN** rspec fails with a message naming the operation `POST /greetings` and the status `200`

#### Scenario: Unrouted requests are not validated
- **WHEN** a request such as `GET /nope` or `GET /greetings` reaches the composed app
- **THEN** the `404` response reaches the caller unchanged and no validation error is raised

#### Scenario: Cucumber validates through the same support
- **WHEN** the Cucumber world builds its handler
- **THEN** `features/support/` loads the same validation support as RSpec, so a mismatched response fails the scenario that produced it

#### Scenario: The Lambda bundle stays free of the test gem
- **WHEN** `git grep -n openapi_first -- lib exe infra` runs, the `Gemfile` is read, and `.github/workflows/ci.yml` is parsed
- **THEN** the search finds nothing, `openapi_first` is declared only in the `:test` group, and the `release` job fails when the staging directory it zips into `greeter-http-<tag>.zip` contains an `openapi_first-*` directory, a step that runs after the bundle install and before the zip step

### Requirement: Releases carry the description
Each release SHALL publish `openapi.yaml`, copied from the tagged commit, as its
own asset `openapi.yaml` with `openapi.yaml.sha256`, so later jobs and consumers
use the released description. The Lambda zip does not contain it, because the
function never reads it.

#### Scenario: The tarball includes openapi.yaml
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the `release` job builds no tarball, and `openapi.yaml` reaches the release only as its own asset, so no `.tar.gz` file is attached by the release step

#### Scenario: The release uploads openapi.yaml with its checksum
- **WHEN** `.github/workflows/ci.yml` is parsed
- **THEN** the `release` job copies `openapi.yaml` into `dist/`, writes `dist/openapi.yaml.sha256` with `sha256sum`, and attaches both in the release step
