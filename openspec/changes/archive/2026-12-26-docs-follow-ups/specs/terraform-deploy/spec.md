# Spec Delta

## ADDED Requirements

### Requirement: The plan gate summary fence is longer than any backtick run

Each step "Gate the plan (release mode)" of `cd.yml` SHALL write the gate's stdout with `tee` to a file under `$GITHUB_WORKSPACE/tmp`, then write the heading, a fence, that file and the closing fence to the job summary. The fence SHALL be longer than any backtick run in the text and at least three backticks. It SHALL be written also when the gate fails, and the step SHALL exit with the gate's code.

#### Scenario: Gate text without backticks gets a three-backtick fence

- **WHEN** each of the three steps runs with a `bin/tf-plan-check` that exits 0 and prints text without a backtick
- **THEN** the summary is the step's heading, a line of exactly three backticks followed by `text`, the text, and a line of exactly three backticks, the same block as before this change, the step exits 0, and the text also reached the step's output

#### Scenario: A backtick run in the gate text gets a longer fence

- **WHEN** each of the three steps runs with a `bin/tf-plan-check` that exits 0 and prints the address `module.api.aws_cloudwatch_log_group.this["a```b"]`
- **THEN** the summary holds one fenced block whose fence is four backticks, the whole address is inside the block, and the summary has no other fence line

#### Scenario: A refused plan still writes the complete block

- **WHEN** each of the three steps runs with a `bin/tf-plan-check` that exits 1 and prints an address with a run of three backticks
- **THEN** the summary holds the heading, an opening fence of four backticks, the whole text and a closing fence of four backticks, and the step exits 1
