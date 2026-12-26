# Spec Delta

## ADDED Requirements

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
