# Design

## Context

See proposal.md for the motivation. Current state, read from the code on 23 December 2026:

- `.github/workflows/ci.yml`, step "Start DynamoDB Local (-sharedDb)" of the job named `Functional Test` (line 275 onward): one `docker run --rm -d --name ddb-local -p 8000:8000 <public ECR reference> -jar DynamoDBLocal.jar -inMemory -sharedDb`, then a loop of up to 30 rounds of `curl -s -o /dev/null http://localhost:8000` and `sleep 1`. The run script has no `shell:` key, so GitHub runs it with `bash -e`.
- `docker run` pulls the image itself, so a refused download is a `docker run` failure with exit 125. That is the failure of run 51275756639.
- `README.md` lines 181 and 450 hold the two commands, both on the public ECR reference. The section "Optional: integration specs against DynamoDB Local" starts near line 168.
- `spec/workflows/ci_dynamodb_local_spec.rb` has two examples, both tagged with the requirement that this change removes. The first expects one `docker run` step that equals the public ECR command. The second expects the README to hold that command twice and expects every `dynamodb-local` in `README.md` and `.github/workflows/` to be inside the public ECR reference. Both need to change, because the workflow now names a second image.
- Docker Hub, read on 23 December 2026 from `https://hub.docker.com/v2/repositories/amazon/dynamodb-local/tags/3.3.2`: the tag `3.3.2` is an OCI image index with digest `sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86`, with amd64 and arm64 entries. The public ECR side was checked by the reviewer (decision D1); this change did not reach AWS.
- `ci.yml` runs on `push`, `pull_request` (all branches), a weekly schedule, `repository_dispatch` and `workflow_dispatch`. The default token has `contents: read`. The Functional Test job (lines 220 to 329) uses no `secrets.` and no registry login.

## Goals / Non-Goals

**Goals:**

- Each of D1 to D6 below is applied exactly as decided.
- Every new OpenSpec scenario maps to exactly one tagged RSpec example.

**Non-Goals:**

- Anything listed under Non-goals in proposal.md.

## Decisions

### D1. Two image references, public ECR first

Tried in this order, the first one that downloads is used:

```
public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
amazon/dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
```

Both have the same tag and digest, so they are the same image. Public ECR stays first because the README uses it and because it is the registry that the existing pin was checked against.

### D2. Each download is `timeout 120 docker pull --quiet <reference>`

A non-zero exit of that command, which includes exit 124 from `timeout`, leads to the next reference. Each failed download prints a `::warning::` line with the reference that failed. When both fail the step prints one `::error::` line and exits non-zero before any `docker run`.

The `run` script is intended to be shaped as follows. It is a sketch for review, not a file of this change. Task 2.1 writes the real one.

```bash
primary=public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
fallback=amazon/dynamodb-local:3.3.2@sha256:6ada631ec7aa5fc83446855eb17233e3dad184fec47477e8140c6c569cfe0c86
if timeout 120 docker pull --quiet "$primary"; then
  image=$primary
else
  echo "::warning::Download of $primary failed. Trying Docker Hub."
  if timeout 120 docker pull --quiet "$fallback"; then
    image=$fallback
  else
    echo "::warning::Download of $fallback failed."
    echo "::error::DynamoDB Local could not be downloaded from public ECR or Docker Hub."
    exit 1
  fi
fi
docker run --rm -d --name ddb-local -p 8000:8000 "$image" -jar DynamoDBLocal.jar -inMemory -sharedDb
# ... the existing wait loop, unchanged ...
```

Both downloads sit in the condition of an `if`, so `bash -e` does not stop on their failure. The only `exit` is the one after both have failed. The two reference strings appear once each, as the values of `primary` and `fallback`, so D6 holds for the script.

### D3. One `docker run`, on the reference that downloaded

There is exactly one `docker run` in the step. It uses `"$image"` and keeps `--rm -d --name ddb-local -p 8000:8000` and `-jar DynamoDBLocal.jar -inMemory -sharedDb`. The wait loop after it is untouched, so a container that never answers still does not fail the step (a non-goal).

### D4. The logic stays in the existing step

No new action, no new script file, no AWS login, no secret and no new permission. A script file would also need a new place for tests to read it from, and the tests already read the `run` text of `ci.yml`.

### D5. The README commands do not change

They keep the public ECR image. One sentence is added to "Optional: integration specs against DynamoDB Local", for example: "CI uses the same digest from Docker Hub when public ECR refuses the download." It names no image and does not contain `dynamodb-local`.

### D6. Where `dynamodb-local` may appear

In `.github/workflows/`, every occurrence of `dynamodb-local` is inside one of the two image names, and the digest is the one in D1. This includes comments, step names and the warning and error text of D2: they say "DynamoDB Local" with a space or name the registry, never the text `dynamodb-local`. In `README.md`, every occurrence is inside the public ECR reference.

### Tests

All four go in `spec/workflows/ci_dynamodb_local_spec.rb` and replace the two examples of the removed requirement. `CI_WORKFLOW` keeps working in place of `ci.yml`.

- Scenarios 1 to 3 read the `run` text of the step from the `Functional Test` job and run it with `bash -e` in a temporary directory. They raise when the job or the step is missing, so they cannot pass by checking nothing.
- `PATH` is the stub directory followed by `/usr/bin:/bin`, and the rest of the environment is cleared. The stub directory holds `docker`, `timeout`, `curl` and `sleep`. Each stub appends one line (its name and arguments) to a log file in the temporary directory. On the CI runner the real `docker` is in `/usr/bin`, so the path alone does not keep it out. The runner helper raises before it starts the script unless all four stubs exist in the stub directory and are executable, and each example also fails when the log is empty.
- `docker` fails a `pull` of the references named in an environment variable of the example, and succeeds otherwise. `curl` succeeds. `sleep` returns at once.
- `timeout` must run the command it is given, because a Mac may not have it. (This Mac has `/opt/homebrew/bin/timeout`; the stub is still needed so the test does not depend on it, and so it can simulate exit 124.) The stub logs its arguments, drops the duration, and runs the rest. For the timeout case of scenario 2 an environment variable makes it exit 124 for one reference without running it.
- Each example compares the whole list of `docker` calls and its order, not the last call. It also compares the `timeout` calls, which must each start with `120 docker pull --quiet`.
- Wrong versions that the examples must catch are modified copies of a good script text kept in the spec file. Each is run through the same runner and expectations, and the expectations must reject it: a different digest on the second reference, `docker run` after both downloads fail, a second download after the first one worked, and a reference with no tag (task 1.4). They test the expectations, not `ci.yml`, so they pass in the red run. What turns each example red is the real script, which has no `docker pull` yet.
- Scenario 4 reads `README.md` and every workflow file, as the current second example does. Its rule accepts the two references of this change in `.github/workflows/` and only the public ECR reference in `README.md`. It is checked on samples as well: a third image, `amazon/dynamodb-local` in the README, an unpinned tag, and the second reference with another digest must each be reported.

## Risks / Trade-offs

- **Both registries can refuse a shared address.** Docker Hub limits unauthenticated pulls to 100 per 6 hours for each IPv4 address or IPv6 /64 subnet (Docker documentation, read 23 December 2026). Runners share addresses, so Docker Hub can refuse too. The step then fails with a visible error. Logging in and caching are non-goals.
- **A full outage of the first registry costs up to 120 seconds per run.** Worst case, both downloads time out: 240 seconds, inside the job's 15 minute timeout.
- **The digest appears twice in `ci.yml` and twice in `README.md`, and an upgrade by hand has to change all four.** The tests compare the second reference in `ci.yml` with the first, and the README commands with the first, so a change to only one fails (the "different digest" wrong version).
- **`docker pull` and `docker run` both name the image.** `docker run "$image"` finds the image in the local store and does not download again.

## Security considerations

Reviewed with `.kiro/steering/security-review.md` on 23 December 2026. That checklist is written for the HTTP handler; the parts that apply to a CI step are the Wave 1 additions (traffic to a deployed stage, tokens and secrets, pinned third parties, event payloads in scripts). The handler items (OWASP API Top 10, input reflection, IAM scope, greeter-core dependency confusion) do not apply: this change touches no handler, role or dependency. No guest name is read or logged.

| ID | Finding | Evidence | Severity | Decision |
|----|---------|----------|----------|----------|
| S1 | A second registry does not weaken the pin. | Both references carry `tag@sha256:<digest>`, and the digest is the same. The Docker daemon checks the manifest it gets against the digest, so the content is fixed by the digest and the registry only delivers it. Docker Hub gives the index digest `sha256:6ada631e...cfe0c86` for the tag `3.3.2` (API read on 23 December 2026). | Low | Accepted. Trust moves from one publisher account to two, but a registry cannot serve other content for the same digest. No code. |
| S2 | An attacker who controls the Docker Hub tag `3.3.2` can move or delete it, but cannot change what the step runs. | The reference has a digest, so a moved or deleted tag has no effect on the download. A deleted image, or a registry that serves content with another digest, makes `docker pull` fail, and the step treats that as a failed download. When it happens to the second reference, the step fails with `::error::` and starts no container. A different image under a different digest would need a change to the workflow, which is a code review. | Low | Accepted. The attack can cause a failure, not a different container. The "different digest" wrong version in the tests guards against an edit that changes only one of the two digests. |
| S3 | The warning and error lines print only text of the script. | The `::warning::` lines print the failed reference, which is a constant of the script. The `::error::` line is a constant. No environment variable, token or event field is printed. Docker's own error text (for example "Data limit exceeded") is not captured by the script and goes to the log as before. A registry that answered with text that starts with `::` could add an annotation or hide log lines; `set-env` and `add-path` commands are disabled by GitHub. | Low | Accepted. Only a compromised registry can do this, and the same text reached the log before this change. Docker's error stays visible because it is the diagnosis. No code. |
| S4 | Pull requests from forks behave the same as other runs. | `ci.yml` has `pull_request` and no `pull_request_target`. A fork run gets a read-only token and no secrets. The step uses no secret and no login, so it is the same anonymous download on a shared address for every actor. A fork can change `ci.yml` in its own run, as it can for every step. The guard is the review of the pull request and the tests that run on main. | Low | Accepted. No fork-specific path to maintain. No code. |
| S5 | The step takes no input that an outsider controls. | The two references are literals in the script. Nothing from `github.event`, a dispatch payload or an input is interpolated into the script, as the Wave 1 rule requires. Both references are quoted when used. | Info | None needed. |
| S6 | The test could reach a real `docker` if a stub were missing. | The examples run a script that calls `docker pull` and `docker run`. With the full `PATH` of a developer's Mac, a missing stub would pull an image and start a container on port 8000. | Low | Fixed in the design: a cleared environment, a `PATH` of the stub directory plus `/usr/bin:/bin`, a check before each run that all four stubs exist and are executable, and an example that fails on an empty log. The check is needed because the CI runner has a real `docker` in `/usr/bin`. Task 1.2 writes it. |
| S7 | Port 8000 stays published on all interfaces. | `-p 8000:8000` is unchanged. This was S3 of the change `ci-and-local-tooling` (accepted there). The runner is ephemeral and holds no secret. | Low | Accepted. Binding to `127.0.0.1` is a non-goal. |
| S8 | Neither this change nor its tests send traffic to a deployed stage or use AWS. | The step downloads two public images. The tests use stubs. Nothing needs `X-Greeter-Synthetic`. Nothing in this change runs AWS, `sam`, `gh`, or `terraform init`, `plan`, `apply` or `import`. | Info | None needed. |

Only S6 turns into a task (1.2). The other findings need no code.

## Open points

None. Two details are chosen by the tasks, not by this design: the exact wording of the `::warning::` and `::error::` lines (the tests check that each warning names its registry image, and that exactly one `::error::` line appears) and the exact README sentence (it must follow D5 and D6).
