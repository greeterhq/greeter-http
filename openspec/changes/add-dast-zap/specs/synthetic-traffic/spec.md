# Spec Delta

## ADDED Requirements

### Requirement: Every ZAP request is marked as synthetic
The ZAP scan in `cd.yml` SHALL send `X-Greeter-Synthetic: true` on every request it makes, whatever the request's body or expected status, so the service counts them in the synthetic key space and leaves real guest counts untouched.

#### Scenario: The scan step sets both ZAP auth-header variables
- **WHEN** the scan step of the `zap` job is read
- **THEN** its `env:` has `ZAP_AUTH_HEADER` equal to `X-Greeter-Synthetic` and `ZAP_AUTH_HEADER_VALUE` equal to `true`, and no `ZAP_AUTH_HEADER_SITE`, so the header applies to every request
