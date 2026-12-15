# ZAP scan of stage (DAST) — greeter-http

The CD pipeline (`.github/workflows/cd.yml`) runs an OWASP ZAP API scan against
the **stage** stack after the k6 load test. A release with a Medium or higher
finding that nobody has accepted never reaches prod: the `zap` job fails, prod
approval is not requested, and `restore-stage` puts the last good release back on
stage. ZAP never targets prod, and every ZAP request carries
`X-Greeter-Synthetic: true`, so it is counted in the synthetic key space.

## Read the result

1. Open the failed CD run and the `ZAP API scan (stage)` job. The last step,
   `Gate on the report`, prints the counts and one line per blocking alert:

   ```
   ZAP alerts by risk - High: 0, Medium: 1, Low: 1, Informational: 0
   BLOCKED pluginid=10038 name="Content Security Policy (CSP) Header Not Set" instances=3
   ZAP gate: BLOCKED
   ```

   The gate never prints request or response data.

2. For the details (URLs, evidence), download the `zap-stage` artifact. It holds
   the JSON, Markdown and HTML reports and can contain request and response
   excerpts from stage.

The gate's exit code tells the cases apart:

| Exit | Meaning |
| --- | --- |
| 0 | Nothing blocks. |
| 1 | Blocked: an alert of Medium or higher has no accepted risk. |
| 3 | An error: the report or `.zap/accepted-risks.yaml` is missing or invalid, the report names no scanned site, or an exception expires more than 90 days ahead. The reason is on stderr. |

Exit 1 only ever means blocked. Do not accept a risk to fix an exit 3.

## Run the gate by hand

```bash
bin/zap-gate spec/fixtures/zap/medium.json spec/fixtures/zap/empty.yaml 2026-12-07
```

The arguments are the report, the accepted-risks file and, optionally, today's
date (`YYYY-MM-DD`, default: today in UTC).

## Accept a risk

Fix the finding when you can. When you cannot, add an entry to
`.zap/accepted-risks.yaml` in a pull request:

```yaml
- pluginid: '10038'
  owner: security@example.com
  reason: The API returns JSON only, so a CSP header adds nothing.
  expires: 2027-03-01
```

- `pluginid` is the id the gate prints. One entry accepts every alert with that
  id, on every path.
- `expires` is `YYYY-MM-DD`, at most 90 days after the day the gate runs. A
  later date makes the gate fail with exit 3.
- The risk is accepted only while `expires` is after the day the gate runs. On
  the expiry date the gate blocks again.

There is no other place for an exception, and no ZAP rules file.

## Renew an exception

Change `expires` in a reviewed pull request, after deciding again that the risk
is still acceptable. Remove the entry when the finding is fixed.

## What to expect

- The scan takes roughly 10 to 25 minutes; the job stops after 40.
- ZAP's traffic reaches stage's API Gateway, which cannot tell it from real
  traffic, so it counts in stage's p95 latency alarm. See the design of the
  `add-dast-zap` change for why that is accepted. Stage's alarm email is empty,
  so nobody is emailed.
