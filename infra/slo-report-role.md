# SLO report role

`greeter-http-slo-report` is the read-only IAM role that the weekly
`.github/workflows/slo-report.yml` workflow assumes through GitHub OIDC to run
`bin/slo-report`. It is created by hand; neither CD nor this repository applies it.

| File | Purpose |
|---|---|
| `infra/slo-report-trust-policy.json` | Who may assume the role |
| `infra/slo-report-policy.json` | What the role may do |

## Create it

Account `757721680185`, region `eu-west-2`. The GitHub OIDC provider
(`arn:aws:iam::757721680185:oidc-provider/token.actions.githubusercontent.com`)
must already exist; the CD role uses it too.

```bash
aws iam create-role --role-name greeter-http-slo-report   --assume-role-policy-document file://infra/slo-report-trust-policy.json   --max-session-duration 3600
aws iam put-role-policy --role-name greeter-http-slo-report   --policy-name greeter-http-slo-report   --policy-document file://infra/slo-report-policy.json
```

Then set the repository variables `AWS_SLO_REPORT_ROLE_ARN`
(`arn:aws:iam::757721680185:role/greeter-http-slo-report`) and `PROD_API_ID`.

## Scoping rationale

- **Trust.** The `sub` claim is `repo:greeterhq/greeter-http:ref:refs/heads/main`
  and the audience is `sts.amazonaws.com`. The workflow uses no GitHub
  environment, because an environment changes `sub`. The condition fixes the
  branch, not the workflow, so any workflow on `main` with `id-token: write` can
  assume the role; branch protection on `main` is what guards that.
- **Permissions.** One action, `cloudwatch:GetMetricData`, on `*`. The action
  supports no resource-level permission and no condition key that narrows the
  namespace, so `*` is the narrowest scope. The role can therefore read every
  CloudWatch metric in the account and region. It cannot call CloudFormation, which
  is why the workflow takes the API id from the variable `PROD_API_ID`.
- **Session.** One hour at most.

`spec/infra/slo_iam_spec.rb` fails when either file gains an action, a
resource, a statement or a looser condition.
