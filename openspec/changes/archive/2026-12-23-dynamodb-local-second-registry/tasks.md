# Tasks

No task in this change commits, pushes, archives or reaches AWS. The user reviews and commits.

## 1. Red tests

Only `spec/workflows/ci_dynamodb_local_spec.rb` changes in this group. Nothing under `.github/` or `README.md` changes until groups 2 and 3. Show each red example failing for the right reason (an expectation failure on the list of `docker` calls, not a syntax error, a `NameError` or a missing file). A slug is the heading lowercased, with each run of non-alphanumerics replaced by `-` and the ends stripped. Each tag has `requirement:` and `scenario:` as adjacent string literals.

- [x] 1.1 Before the first write under `spec/`, check that the test guard is open. When a write is blocked or the opening has expired, stop and ask the user to open it again. Do not work around it, and report any `Guard:` line of `bin/agent-stop-check`.
- [x] 1.2 In `spec/workflows/ci_dynamodb_local_spec.rb`, delete the two examples of the removed requirement and keep `CI_WORKFLOW` in place of `ci.yml`, with the `Functional Test` lookup that raises when the job or the step is missing. Add helpers:
  - one that returns the `run` text of the step that holds the DynamoDB Local download and `docker run`, and raises when it is missing;
  - one that writes stubs for `docker`, `timeout`, `curl` and `sleep` into a temporary directory, each appending one line (its name and its arguments) to a log file there. `docker pull` fails for the references that an environment variable names, and succeeds otherwise. `curl` exits 0. `sleep` returns at once. `timeout` logs its arguments, drops the duration, and runs the rest, so it works on a Mac without `timeout` (this Mac has the Homebrew one, which the stub does not use). For the timeout case an environment variable makes it exit 124 for one reference without running it;
  - one that runs a script text with `bash -e` in that temporary directory, with a cleared environment and `PATH` set to the stub directory followed by `/usr/bin:/bin` (security review S6), and returns the exit status, stdout and the list of `docker` and `timeout` calls in order. It raises before it starts the script unless all four stubs exist in that directory and are executable, because the CI runner has a real `docker` in `/usr/bin`. It also fails when the log is empty.
- [x] 1.3 Four examples, tagged with requirement `ci-starts-a-pinned-dynamodb-local-image-from-one-of-two-registries`. Each of the first three runs the real script and compares the full list of `docker` calls in order, not only the last call. Verify as stated per example.
  - scenario `the-public-ecr-image-is-used-when-it-downloads`: exit 0, `docker` calls exactly `pull --quiet <ECR reference>` then `run --rm -d --name ddb-local -p 8000:8000 <ECR reference> -jar DynamoDBLocal.jar -inMemory -sharedDb`, one `timeout` call that starts with `120 docker pull --quiet`, no `::warning::` or `::error::` line, and no Docker Hub reference in the log. **Fails**: the script has no `docker pull`, so the list has only the `docker run`.
  - scenario `docker-hub-is-used-when-the-public-ecr-download-fails`: run twice, once with the ECR pull failing by exit 1 and once by the `timeout` stub exiting 124. Exit 0, one `::warning::` line that contains the ECR reference, and a `docker` call list of the ECR pull (absent in the timeout case, where the stub ends it first), `pull --quiet <Hub reference>`, then one `run` with the Hub reference and the same other arguments. **Fails**: the script never pulls.
  - scenario `the-step-fails-when-neither-registry-gives-the-image`: both pulls fail. Non-zero exit, one `::warning::` line for each reference, exactly one `::error::` line, and the `docker` calls are exactly the two pulls. **Fails**: the script exits 0 after one `docker run`.
  - scenario `the-readme-uses-the-public-ecr-image-and-nothing-names-another-image`: the README holds two `docker run` commands equal to the ECR command, every `dynamodb-local` in `README.md` is inside the ECR reference, and every one in each file of `.github/workflows/` is inside the ECR or the Hub reference. **Passes already**: the repository names only the ECR image today. The rule is still proven on samples (task 1.4).
- [x] 1.4 Wrong versions, inside the examples above. Each is a modified copy of a good script text that is kept in the spec file as a constant, and is run through the same runner and expectations. The example fails the sample when the expectations do not reject it. They pass in the red run, because they test the expectations and not `ci.yml`. The real-script expectation of task 1.3 is what turns the example red.
  - in scenario 1: a second `docker pull` after the first one worked (a Hub pull with the ECR pull succeeding), and a first reference with no tag;
  - in scenario 2: the Hub reference with a different digest, and the Hub reference with no tag;
  - in scenario 3: `docker run` after both downloads fail (the `exit 1` removed);
  - in scenario 4, on text samples: a third image, `amazon/dynamodb-local` in the README, an unpinned `aws-dynamodb-local` tag, and the Hub reference with another digest.
- [x] 1.5 Run `bundle exec rspec spec/workflows/ci_dynamodb_local_spec.rb`, with the output sent to a file under `/tmp`, and read that file. Verify that exactly the three examples marked **Fails** fail, each for the reason stated, and that the example of scenario 4 passes. Then run `bundle exec rspec spec/workflows`, with the output sent to a file under `/tmp`, and verify that no other file in that folder fails.

## 2. Implementation

Make the group 1 examples pass. No file under `spec/` or `features/` changes in this group. When an example looks wrong, stop and say so.

- [x] 2.1 In `.github/workflows/ci.yml`, replace the `run` text of the step "Start DynamoDB Local (-sharedDb)" with the script of design.md D2 and D3: two downloads, each `timeout 120 docker pull --quiet <reference>`, the `::warning::` lines, the `::error::` line and `exit 1`, one `docker run ... "$image" -jar DynamoDBLocal.jar -inMemory -sharedDb`, and the existing wait loop unchanged. No new action, script file, login, secret or permission. Every `dynamodb-local` in the file stays inside one of the two references (D6).
- [x] 2.2 Run `bundle exec rspec spec/workflows/ci_dynamodb_local_spec.rb`, with the output sent to a file under `/tmp`, and read that file. All four examples pass.

## 3. Documentation

- [x] 3.1 In `README.md`, in "Optional: integration specs against DynamoDB Local", add one sentence after the `docker run` block, as in design.md D5: CI uses the same digest from Docker Hub when public ECR refuses the download. It must not contain `dynamodb-local`. Change nothing else in the README, and leave both commands as they are.
- [x] 3.2 Run `bundle exec rspec spec/workflows/ci_dynamodb_local_spec.rb`, with the output sent to a file under `/tmp`, and read that file. All four examples still pass.

## 4. Verification

- [x] 4.1 Run `bundle exec rspec`, with the output sent to a file under `/tmp`, and read only the summary lines of that file. Do not read the full-suite hook output.
- [x] 4.2 Run `bundle exec rubocop spec/workflows/ci_dynamodb_local_spec.rb`, with the output sent to a file under `/tmp`, and read that file. No offence.
- [x] 4.3 Run `bundle exec cucumber`, with the output sent to a file under `/tmp`, and read the summary. This change adds no feature and is expected to leave the result as it was.
- [x] 4.4 Run `openspec validate dynamodb-local-second-registry --strict --no-interactive`, with the output sent to a file under `/tmp`, and read that file. It passes.
- [x] 4.5 Run `git status --short` and `git diff --stat`, with the output sent to a file under `/tmp`, and verify that only `.github/workflows/ci.yml`, `README.md`, `spec/workflows/ci_dynamodb_local_spec.rb` and the files of this change differ.
- [x] 4.6 No task of this change commits, pushes, archives (`openspec archive`) or reaches AWS, and none runs `aws`, `sam`, `gh`, or `terraform init`, `plan`, `apply` or `import`. The user commits and archives after review. The first real proof of the step is the next CI run on main, which only the user can watch.
