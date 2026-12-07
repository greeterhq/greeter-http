# synthetic-traffic Specification

## Purpose

Keeps traffic that this repository's own tools send to a deployed stage out of
real guest counts and real-user log views, by marking every such request as
synthetic.

## Requirements

### Requirement: Repository tools mark deployed-stage traffic as synthetic
Every tool in this repository that sends requests to a deployed stage SHALL
send the header `X-Greeter-Synthetic: true` on every request it makes,
whatever the request's body or expected status.

#### Scenario: Post-deploy smoke script marks every request
- **WHEN** the post-deploy smoke script runs against a base URL and completes both of its checks (the greeting that is sent twice and the malformed-JSON request that expects 400)
- **THEN** every request the base URL receives carries `X-Greeter-Synthetic: true`

#### Scenario: Deployed load generator marks every request
- **WHEN** the deployed load generator sends greetings to a base URL
- **THEN** every request the base URL receives carries `X-Greeter-Synthetic: true`

#### Scenario: The k6 SLO script marks every request
- **WHEN** `perf/k6/slo.js` sends requests to a base URL, in its warm-up and in its measured phase
- **THEN** every request the base URL receives carries `X-Greeter-Synthetic: true`

### Requirement: Every ZAP request is marked as synthetic
The ZAP scan in `cd.yml` SHALL send `X-Greeter-Synthetic: true` on every request it makes, whatever the request's body or expected status, so the service counts them in the synthetic key space and leaves real guest counts untouched.

#### Scenario: The scan step sets both ZAP auth-header variables
- **WHEN** the scan step of the `zap` job is read
- **THEN** its `env:` has `ZAP_AUTH_HEADER` equal to `X-Greeter-Synthetic` and `ZAP_AUTH_HEADER_VALUE` equal to `true`, and no `ZAP_AUTH_HEADER_SITE`, so the header applies to every request
