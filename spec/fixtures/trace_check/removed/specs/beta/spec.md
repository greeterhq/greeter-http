# beta Specification

## Purpose

Fixture for spec/trace_check_spec.rb (requirements removed by a change). Not a
real capability.

## Requirements

### Requirement: Kept requirement
Tagged by examples/kept.rb.

#### Scenario: Kept scenario
- **WHEN** x
- **THEN** y

### Requirement: Removed by active change
No test is tagged with it; the active change in changes/active-change removes it.

#### Scenario: Removed scenario
- **WHEN** x
- **THEN** y

### Requirement: Removed by archived change
No test is tagged with it; only the archived change removes it, so it still
needs a tagged test.

#### Scenario: Archived removed scenario
- **WHEN** x
- **THEN** y
