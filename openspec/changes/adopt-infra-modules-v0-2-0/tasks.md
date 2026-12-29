# Tasks

No task runs a command that reaches AWS, `sam`, `gh`, `pinact`, or `terraform init`,
`plan`, `apply` or `import` against a backend. The agent may run `rspec`, `rubocop`,
`conftest verify`, `openspec validate` and `bin/tf-check` (it runs `terraform fmt`,
`terraform init -backend=false`, `terraform validate`, `terraform test`, tflint and
Checkov with the AWS variables removed). Every command's output is redirected to a
file under `/tmp` and read from there. Writing under `spec/`,
`policy/plan/*_test.rego` and `infra/terraform/*/tests/` needs the user to open the
test guard first. No task commits, merges, applies, cuts a release, edits
`.talismanrc`, or changes `docs/adr/0004`, the inventories, the archive, either lock
file or any `.tfvars` file.

## 1. Red tests

Files: `spec/infra/terraform_root_spec.rb`, `spec/infra/terraform_shared_root_spec.rb`,
`policy/plan/iam_test.rego`, `spec/policy/plan_policy_spec.rb`, and the comments of
`infra/terraform/greeter-http/tests/each-slo-input-is-derived-from-docs-slos-yaml.tftest.hcl`,
`infra/terraform/greeter-http/tests/backstop-alarms-stay-in-place.tftest.hcl` and
`infra/terraform/greeter-http/tests/each-slo-input-equals-the-module-default.tftest.hcl`
(design.md, "Test plan"). Every existing example keeps its `requirement:` and
`scenario:` slugs. `spec/support/policy_plan.rb` does not change.

- [x] 1.1 In `spec/infra/terraform_root_spec.rb`: set `module_sha` to
  `6377b585b18405b632073899bdedde424a66c958`. Add a spec-local method
  `module_ref_problems(text)` that removes comment lines first and returns one message
  per problem: a module source that is not exactly
  `<module_url>/<name>?ref=${local.module_ref}`, a set of module names that is not the
  four, a number of `module_ref` assignments other than one, an assignment outside a
  `locals` block, and a value that is not the string literal of `module_sha` (a trailing
  `# v0.2.0` comment is allowed). Rewrite the tagged example of the scenario
  `modules-are-pinned-to-the-v0-1-0-commit` to expect `module_ref_problems(tf_text)` to
  be empty, and keep its tags. Add a `describe` with untagged failure examples on copies
  of the expected text, each expecting exactly the one message it causes: a commented
  `# module_ref = "<commit>"` and no assignment; a second `module_ref` in another
  `locals` block; a literal `?ref=<commit>` in one source; `module_ref` outside `locals`;
  the v0.1.0 commit as the value; a short value; an upper-case value; a value from a
  variable; a fifth module block. Add one example that the expected text, with a
  trailing `# v0.2.0` and a comment that holds `module_ref`, has no problem.
- [x] 1.2 Do the same in `spec/infra/terraform_shared_root_spec.rb` for five module blocks
  (`cd_prod_role`, `cd_stage_role`, `slo_report_role`, `drift_role`, `plan_role`) with the
  `github-oidc-role` source; `module_source` ends in `?ref=${local.module_ref}`. The
  example that locks only the aws provider keeps its tags and does not change.
- [x] 1.3 In `policy/plan/iam_test.rego`: change the five-action test to four allowlisted
  actions, and keep the five-other-actions test. Add tests, on all five carriers, for
  `cloudwatch:PutMetricData` on `"*"` with each passing value (a string, a list, extra key
  next to it, another operator next to it, the action in another letter case, the action in
  a list with `s3:ListAllMyBuckets`) and each denial of the new scenario (no `Condition`,
  `""`, `[]`, `["Custom/App", ""]`, `["Custom/App", 5]`, `5`, `StringLike`,
  `StringEqualsIgnoreCase`, another key under `StringEquals`, a `Condition` that is a string,
  a list and `null`). Add the same for `arn:*` with `iam-broad-resource`, and a test that
  `["*", "arn:*"]` with `s3:GetObject` still gives both messages. Replace the canary
  statements by those of v0.2.0 (`s3:ListAllMyBuckets` alone, then `PutMetricData` alone with
  `StringEquals` `cloudwatch:namespace` `CloudWatchSynthetics`) and their comment by the
  v0.2.0 commit. Replace the test of the five allowlisted actions in one list on a broad
  Resource by the four actions plus the conditioned `PutMetricData`.
- [x] 1.4 In `spec/policy/plan_policy_spec.rb`: rewrite the example of
  `the-allowlist-holds-exactly-five-actions` (four pass, the conditioned `PutMetricData`
  passes, the unconditioned one and the five other actions are denied). Add one example
  tagged `scenario: 'putmetricdata-on-resource-star-needs-a-namespace-condition'` with the
  requirement slug of the other examples of that requirement, with the cases of the new
  scenario built by `pplan.allow(...).merge('Condition' => ...)` and run through
  `expect_cases_on_every_carrier`. Rewrite the example of
  `only-an-action-off-the-allowlist-makes-a-broad-resource-a-denial` as the scenario now
  says. Change `canary_statements` and its comment to v0.2.0 and the commit
  `6377b585b18405b632073899bdedde424a66c958`.
- [x] 1.5 In the three `.tftest.hcl` files, drop the version from the comment:
  "owned by greeter-infra-modules v0.1.0 and its tests" becomes "owned by
  greeter-infra-modules and its tests"; "the module's own tests at greeter-infra-modules
  v0.1.0" becomes "the module's own tests in greeter-infra-modules"; "The defaults of the
  observability module at greeter-infra-modules v0.1.0" becomes "The defaults of the
  observability module of greeter-infra-modules". Change nothing else in them.
- [x] 1.6 Run `bundle exec rubocop spec/` (no offenses), `bundle exec rspec
  spec/infra/terraform_root_spec.rb spec/infra/terraform_shared_root_spec.rb`,
  `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/policy/plan_policy_spec.rb` and
  `conftest verify --policy policy/plan`, each output in a file. Verify exactly the red
  and green results of the table in design.md ("Which tests fail before the
  implementation"): the two rewritten tagged root examples fail with the expectation
  message of `module_ref_problems`; the four tagged policy examples (allowlist, new
  scenario, broad Resource, unit test file) fail on an exit code or a missing message, not
  on a `NameError` or a syntax error; the rego tests that fail are the new denial tests,
  with an expectation failure; every other example and rego test passes.

## 2. The plan policy

- [ ] 2.1 In `policy/plan/iam.rego` (design.md D3): remove `cloudwatch:putmetricdata` from
  `allowlist`, which keeps four actions; add `permitted`, `namespace_limited` and
  `valid_namespaces` (with `every`); make `iam-wildcard-resource` and `iam-broad-resource`
  use `not permitted(pair.statement, action)`; update the comments above the allowlist and
  the rules. The rule ids, the message format and `plan.message` stay as they are, and the
  file uses none of the builtins `bin/tf-check` rejects. Verify
  `conftest verify --policy policy/plan` exits 0 and
  `GREETER_TERRAFORM_TESTS=1 bundle exec rspec spec/policy/plan_policy_spec.rb` passes
  completely.

## 3. The two roots

- [ ] 3.1 In `infra/terraform/greeter-http/main.tf` (design.md D1): add the block
  `locals { module_ref = "6377b585b18405b632073899bdedde424a66c958" # v0.2.0 }` (one
  attribute line, written in the multi-line form `terraform fmt` expects) with a
  two-line comment, above the first module block, and end the four module sources in
  `?ref=${local.module_ref}`. Change no other line.
- [ ] 3.2 In `infra/terraform/shared/main.tf`: the same block after the header comment, and
  the five module sources. Change no other line.
- [ ] 3.3 Verify `terraform fmt -check -recursive infra/terraform` exits 0,
  `bundle exec rspec spec/infra` passes, `git diff --stat` for both roots shows only the
  `main.tf` files and the three test-comment files, and `git diff --stat --
  'infra/terraform/*/.terraform.lock.hcl'` is empty.

## 4. Docs

- [ ] 4.1 In `docs/runbooks/adopt-terraform.md`, section "Policy on pull request"
  (design.md D7): the module inputs are read at v0.2.0, after the reader checks they are
  unchanged; the entries of `iam-wildcard-resource` and `iam-broad-resource` each say that
  `cloudwatch:PutMetricData` needs `Condition` `StringEquals` `cloudwatch:namespace` with a
  non-empty value, and `iam-wildcard-resource` still names `policy/plan/iam.rego` and the
  allowlist; two paragraphs after the list give the rollback of design.md D5 (two pull
  requests, policy first; fix forward is preferred) and how to move to a later module
  version (one `module_ref` line per root). The new text names no rule id in a paragraph of
  its own, holds no `@` and no run of twelve digits, and every command is checked against
  the module repository at its tag. Do not change "Releases" (design.md D6). Verify
  `bundle exec rspec spec/docs` passes.
- [ ] 4.2 In `.kiro/steering/terraform.md`, line 10: the `?ref=${local.module_ref}` form,
  the v0.2.0 commit, and `git -C ../greeter-infra-modules show v0.2.0:modules/<name>/variables.tf`.
  Change no other line.
- [ ] 4.3 In `infra/terraform/shared/policies/README.md`, line 5: `greeter-infra-modules
  v0.2.0`. Change no other line.
- [ ] 4.4 In `docs/runbooks/adopt-terraform.md`, section "Apply a change to the CD
  policies": reword only the two sentences about the move to v0.2.0 as history, as
  design.md D7 says. Keep the general rule and every step. Verify `bundle exec rspec
  spec/docs` passes.

## 5. Verify and docs

- [ ] 5.1 Run `bin/tf-check`, output in a file, and verify it exits 0 (it covers
  `conftest verify`, `terraform fmt`, `init -backend=false`, `validate`, tflint, Checkov and
  `terraform test` for both roots, so it also tests a local in a module source with this
  repository's tool versions).
- [ ] 5.2 Run `bin/agent-stop-check`, output in a file, and verify it reports no failure.
  A `Guard:` line is reported to the user, and the change it names is not undone.
- [ ] 5.3 Run `bundle exec rubocop` and verify no offenses.
- [ ] 5.4 Run `openspec validate --all --strict`, and verify it passes.
- [ ] 5.5 Run `git grep -n -e 2ea83eaebbbd528d61875803761bb2b8db5983e8 -e 'v0\.1\.0'` outside
  `openspec/changes/archive`, and verify the only remaining hits are the ones this change
  keeps on purpose (the rollback text of the runbook, the module-input check of the
  runbook, this change, the scenario name "Modules are pinned to the v0.1.0 commit", the
  main specs under `openspec/specs` until this change is archived, `docs/adr/0004`,
  `README.md` tag examples and `ci.yml`).

## After the merge (the user, not the agent)

Before the commit: update `.talismanrc` for the changed and new files (design.md, "Files
that need the user"), and open the test guard for the red tests (tasks 1) with
`tests-open`.

1. Read the two plan comments on the pull request, stage and prod. Each shows
   `import 0, add 0, change 1, destroy 0`, one update of
   `module.observability.aws_iam_role_policy.canary`, and `policy: pass`. The output
   `root_ref` is not in the comment (design.md D2).
2. Read the Infracost comment. If it is wrong, or fails with an error about a module
   source, the fallback is literal refs plus the same test (design.md D1).
3. Merge. Apply on merge starts.
4. Let stage apply. Read its summary: the plan has the one update and the `root_ref`
   output.
5. Check the stage canary (design.md S1): the next two runs pass, new `SuccessPercent`
   data arrives, `CanarySuccessAlarm` is not in ALARM.
6. Approve prod. Check the prod canary the same way.
7. Run the drift workflow by hand (it fails until prod is applied, design.md D4). Expect
   success for both environments.
8. Plan the shared root as "Adopt the shared roles" does (`init` first, because the
   module `ref` changed). Expect `No changes`.

If a canary check fails: do not approve prod, and fix forward with a new module version
(design.md D5). Rollback is two pull requests, the policy first, then the module version.
Cut the next release from a commit that holds this merge, after both applies (design.md
D6).
