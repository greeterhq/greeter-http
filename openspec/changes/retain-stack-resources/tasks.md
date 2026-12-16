# Tasks

## 1. Red tests

- [x] 1.1 Write `spec/infra/template_retention_spec.rb` with the retention helper and three examples tagged `requirement: 'every-template-resource-is-retained'` and `scenario: 'every-resource-has-both-retain-attributes'`, `'a-resource-missing-either-attribute-is-reported-by-name'` and `'generated-resources-inherit-the-attributes'`; verify with `bundle exec rspec spec/infra/template_retention_spec.rb` that the first example fails with an expectation failure listing all 21 resource names, the third fails on `GreeterFunction` and `HttpApi`, and the second passes
- [x] 1.2 Run `bundle exec rubocop spec/infra/template_retention_spec.rb` and verify no offenses
- [x] 1.3 Load the template in `spec/infra/template_retention_spec.rb` with `YAML.safe_load_file(..., aliases: true)` and no `permitted_classes` (design.md S5); verify `grep -nE 'YAML\.(load|unsafe_load)|permitted_classes' spec/infra/template_retention_spec.rb` prints nothing

## 2. Add the attributes

- [ ] 2.1 Add `DeletionPolicy: Retain` and `UpdateReplacePolicy: Retain` to every resource in `infra/template.yaml`, including `PagingEmailSubscription`, `GreeterFunction` and `HttpApi`, without changing any other line; verify `bundle exec rspec spec/infra/template_retention_spec.rb` passes all three examples
- [ ] 2.2 Leave the version unchanged; verify `git diff main --name-only` lists no version file

## 3. Verify and docs

- [ ] 3.1 Run `sam validate --lint -t infra/template.yaml` and verify it reports the template as valid
- [ ] 3.2 Run `git diff main -- infra/template.yaml` and verify every changed line is an added `DeletionPolicy: Retain` or `UpdateReplacePolicy: Retain` line (42 added lines, 0 removed)
- [ ] 3.3 Run `bundle exec rspec`, `bundle exec cucumber` and `bundle exec rubocop` and verify all pass
- [ ] 3.4 Run `openspec validate retain-stack-resources --strict` and verify it passes
