## MODIFIED Requirements

### Requirement: The report role trusts only this repository's main branch

`infra/slo-report-trust-policy.json` SHALL have exactly one statement:
`sts:AssumeRoleWithWebIdentity` for the GitHub OIDC provider
`arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com`,
with `StringEquals` on `token.actions.githubusercontent.com:aud` =
`sts.amazonaws.com` and `token.actions.githubusercontent.com:sub` =
`repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`, and nothing
else. That is the immutable subject GitHub sends for this repository, which uses
`use_immutable_subject: true`. The earlier form `repo:greeterhq/greeter-http:ref:refs/heads/main`
SHALL fail the spec, because GitHub no longer sends it and AWS refuses the token.

#### Scenario: The trust policy is exact

- **WHEN** `infra/slo-report-trust-policy.json` is parsed
- **THEN** it has exactly one statement, with Effect `Allow`, the principal `Federated` equal to the provider ARN and nothing else in `Principal`, the action `sts:AssumeRoleWithWebIdentity`, and a `Condition` with only `StringEquals`, which has exactly the `aud` and `sub` keys, `aud` equal to `sts.amazonaws.com` and `sub` equal to `repo:greeterhq@343557488/greeter-http@1411751625:ref:refs/heads/main`

#### Scenario: The old repository subject is rejected

- **WHEN** the trust policy's `sub` is `repo:greeterhq/greeter-http:ref:refs/heads/main`
- **THEN** the spec fails and names the condition, the value found and the immutable subject expected
