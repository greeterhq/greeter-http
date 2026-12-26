# Spec Delta

## ADDED Requirements

### Requirement: The drift summary fence is longer than any backtick run

In the exit code 2 branch of the step "Plan for drift", the resource addresses and the `Plan:` line SHALL be written to their own file under `tmp/`, and that file SHALL go to the job summary in a fence longer than any backtick run in it and at least three backticks. `planned=true`, the exit codes, the log and every other summary text SHALL stay as they are.

#### Scenario: Addresses without backticks get a three-backtick fence

- **WHEN** the plan step runs with a `terraform` that exits 2 and prints `# module.api.aws_lambda_function.this will be updated in-place` and `Plan: 0 to add, 1 to change, 0 to destroy.`
- **THEN** the summary is `### Drift (stage)`, a blank line, a line of exactly three backticks followed by `text`, the address, the `Plan:` line and a line of exactly three backticks, the output file has `planned=true`, and the step exits 1

#### Scenario: An address with a backtick run gets a longer fence

- **WHEN** the plan step runs with a `terraform` that exits 2 and prints the address `module.api.aws_cloudwatch_log_group.this["a```b"]` and a `Plan:` line
- **THEN** the summary holds one fenced block whose fence is four backticks, the whole address and the `Plan:` line are inside the block, and the summary has no other fence line
