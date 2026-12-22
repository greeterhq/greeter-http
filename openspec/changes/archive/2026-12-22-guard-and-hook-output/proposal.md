## Why

The test guard (`bin/guard-test-edits`, run by the `protect-tests-during-apply`
hook) was measured on Kiro 1.7.54 with the guard closed:

- `fs_write` into `spec/` is blocked, also from a sub-agent.
- `cd spec && echo probe > file` and `ruby /tmp/script.rb`, where the script writes
  under `spec/`, are not blocked. The guard looks at one simple command at a time
  and cannot see what a script does.
- The guard was once left open overnight, and the agent then wrote a spec before it
  was meant to.
- The `full-suite-when-agent-stops` hook takes 123 seconds against a timeout of 300
  and prints 1785 lines when everything passes. The one line that matters is lost.

So a protected file can change while the guard is closed and nobody is told, the
guard stays open until someone remembers it, and the end-of-turn hook is noisy.

## What Changes

- **The opening of the guard expires.** The flag counts as open only when `find
  -mmin -240` finds it. An expired flag counts as closed, with the log reason
  `... flag expired` and a message that the user must run `tests-open` again. The
  script never deletes the flag. (design.md D1)
- **`bin/guard-test-edits --changed`** lists each protected path with an uncommitted
  change, using the same protected-path pattern as hook mode. (D2)
- **New script `bin/agent-stop-check`** becomes the command of the
  `full-suite-when-agent-stops` hook. It reports a protected change made while the
  guard was closed (a `Guard:` line), reports an open guard in one line, runs
  rspec, cucumber and `openspec validate` as today, and prints at most 40 lines and
  3000 characters. The full output of each command goes to `tmp/agent-stop-check/`.
  (D3)
- **More is protected.** `bin/agent-stop-check` and `policy/**/*_test.rego` at any
  depth. A leading `tool::` is removed from the tool name before the script decides.
  `createHook` is blocked while the guard is closed, and is added to the hook
  matcher. No new shell pattern is added: shell writes are caught at the end of the
  turn by `bin/agent-stop-check`, not before they happen. (D4)
- **Docs.** The header comment of `bin/guard-test-edits`, the hook descriptions and
  `.kiro/steering/testing-discipline.md` get one or two sentences each. (D5)
- **Tests.** New spec files under `spec/bin/` and one helper under `spec/support/`.
  No existing spec file changes.

## Capabilities

### New Capabilities

- `agent-test-guard`: when the test guard is open, how a protected change made while
  it was closed is reported at the end of the turn, what the end-of-turn hook prints,
  and which paths and tools the guard protects.

### Modified Capabilities

None.

## Impact

- Repos touched: `greeter-http` only. `greeter-core` is not affected and no file
  under `lib/` changes. No other repository is touched.
- New files: `bin/agent-stop-check`, `spec/support/guard_sandbox.rb` and the spec
  files listed in tasks.md group 1.
- Changed files: `bin/guard-test-edits`, `.kiro/hooks/tdd-guards.json`,
  `.kiro/steering/testing-discipline.md`.
- Not changed: `spec/bin/guard_test_edits_spec.rb` and every other existing file
  under `spec/` and `features/`, `.rspec`, every formatter, `.talismanrc`, CI, the
  workflows, `infra/`, `policy/`, the Lambda package, `lib/` and `~/.bashrc` (where
  the user's `tests-open` lives).
- The agent runs no command that reaches AWS, does not commit, and does not run
  `sam`, `gh`, `pinact` or `terraform init/plan/apply/import`.

## Non-goals

- No change to CI, to any workflow, to Terraform or to the Lambda package.
- No fingerprint or cache to skip the suite. The suite runs on every Stop.
- No change to `greeter-core` or to any other repository.
- No release is cut.
- No new shell pattern in the guard. Blocking shell writes before they happen is not
  attempted. The end-of-turn check reports them afterwards.
- No change to `.rspec` or to any formatter.
