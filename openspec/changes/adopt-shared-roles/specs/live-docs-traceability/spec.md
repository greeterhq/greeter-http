# Spec Delta

## MODIFIED Requirements

### Requirement: Every requirement has a tagged test
Every `### Requirement:` heading SHALL be covered by at least one RSpec example
tagged `requirement: '<slug>'` or one Cucumber scenario tagged
`@requirement-<slug>`, except a requirement that an active change (under
`openspec/changes/`, not `archive/`) lists under REMOVED Requirements. A slug is
the heading lowercased, each run of characters other than a-z and 0-9 replaced
by one `-`, and `-` trimmed from both ends. Scenario slugs come the same way.

#### Scenario: Slug rule turns headings into slugs
- **WHEN** the slug function is given the headings in the slug table (for example `Greet a guest and return a running count`, `Surfaces control/escape characters as an error`, `Gate ref and acceptance_ref must agree`, `Clock#now raises NotImplementedError`, `Equal names agree across ==, eql?, hash, and uniq`, `"  --Leading and trailing!!  "`) and every real requirement and scenario heading in this repo
- **THEN** it returns `greet-a-guest-and-return-a-running-count`, `surfaces-control-escape-characters-as-an-error`, `gate-ref-and-acceptance-ref-must-agree`, `clock-now-raises-notimplementederror`, `equal-names-agree-across-eql-hash-and-uniq`, `leading-and-trailing` for the examples, and a string of only lowercase letters, digits and single hyphens, unique within its capability, for every real heading

#### Scenario: Requirement with no tagged test fails and is named
- **WHEN** the trace check runs against a fixture `spec.md` containing a requirement that no RSpec example or Cucumber scenario is tagged with
- **THEN** rspec fails with a message naming that requirement's slug and the fixture file

#### Scenario: Greeting-counter scenarios are tagged one to one
- **WHEN** `features/greeting_counter.feature` is read
- **THEN** each of its 13 scenarios has exactly one `@requirement-<slug>` and one `@scenario-<slug>` tag matching a `greeting-counter` heading, all seven requirements are covered, and the feature has no feature-level `@requirement-` tag

#### Scenario: A requirement removed by an active change needs no tagged test
- **WHEN** the trace check runs against a fixture main `spec.md` with two untagged requirements, one listed under REMOVED Requirements by an active change and the other only by a change under `changes/archive/`
- **THEN** it reports no problem for the first, and still reports the second as having no tagged test
