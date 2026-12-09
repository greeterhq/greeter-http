# security-headers Specification

## Purpose
Makes every response greeter-http produces carry three fixed browser-hardening headers, so a security scan of any response finds them set to the same values. The values come from the build, never from a request.

## Requirements

### Requirement: Successful greetings carry security headers
The system SHALL include these headers, with exactly these values, on every successful greeting response: `X-Content-Type-Options: nosniff`, `Strict-Transport-Security: max-age=31536000; includeSubDomains` and `Cross-Origin-Resource-Policy: same-origin`.

#### Scenario: Created greeting carries all three headers
- **WHEN** a client sends a valid greeting request with a fresh idempotency key and the system responds `201 Created`
- **THEN** the response has `X-Content-Type-Options` equal to `nosniff`, `Strict-Transport-Security` equal to `max-age=31536000; includeSubDomains` and `Cross-Origin-Resource-Policy` equal to `same-origin`

#### Scenario: Replayed greeting carries all three headers
- **WHEN** a client repeats a greeting request with the same idempotency key and name and the system responds `200 OK`
- **THEN** the response has the same three security headers with the same values as on the `201`

### Requirement: Rejected requests carry security headers
The system SHALL include the three security headers, with the same values, on every rejection response, including a `404` for a path the service does not route, without changing the status code or body of that response.

#### Scenario: Malformed or missing-key request carries all three headers
- **WHEN** a client sends malformed JSON, or omits the idempotency key, and the system responds `400 Bad Request`
- **THEN** the response has the three security headers with their fixed values

#### Scenario: Key reuse carries all three headers
- **WHEN** a client reuses an idempotency key with a different name and the system responds `409 Conflict`
- **THEN** the response has the three security headers with their fixed values

#### Scenario: Oversized body carries all three headers
- **WHEN** a client sends a body larger than the cap and the system responds `413`
- **THEN** the response has the three security headers with their fixed values

#### Scenario: Invalid name carries all three headers
- **WHEN** a client sends an invalid name and the system responds `422 Unprocessable Entity` with error `invalid_name`
- **THEN** the response has the three security headers with their fixed values

#### Scenario: Unrouted path carries all three headers
- **WHEN** a client sends a request to a path the service does not route and the system responds `404`
- **THEN** the response has the three security headers with their fixed values

### Requirement: Storage failures carry security headers
The system SHALL include the three security headers, with their fixed values, on a `503` response caused by transient storage failure, in addition to its `Retry-After` header.

#### Scenario: Storage unavailable carries all three headers
- **WHEN** storage is transiently unavailable and the system responds `503` with `Retry-After`
- **THEN** the response has the three security headers with their fixed values and still has `Retry-After`

### Requirement: Unexpected errors carry security headers
The system SHALL include the three security headers, with their fixed values, on a `500` response produced when an unexpected exception is mapped to an error response.

#### Scenario: Unexpected exception carries all three headers
- **WHEN** an unexpected non-storage exception is raised while handling a greeting and the system responds `500` with error `internal_error`
- **THEN** the response has the three security headers with their fixed values

### Requirement: Security header values are fixed by the build
The system SHALL set the three security headers from constants only, never from request input or environment variables. When the wrapped application sets one of these headers, in any letter case, the system SHALL replace it, so each header appears once.

#### Scenario: Inner application value is replaced without a duplicate
- **WHEN** the wrapped application itself returns a different value for one of the three headers, written in a different letter case
- **THEN** the response has that header once, with the fixed value, and no copy of it under another letter case
