# Spec Delta

## ADDED Requirements

### Requirement: Local pact verification starts on three distinct free ports
Local Pact provider verification SHALL use three distinct free ports for the provider setup server, `http_port` and `pact_proxy_port`. When startup fails with `Errno::EADDRINUSE`, it SHALL retry with newly chosen ports, for at most 3 attempts in total. Any other error SHALL NOT be retried.

#### Scenario: The three ports are distinct
- **WHEN** the local verification options are built, with a port picker that would return the same port twice in a row
- **THEN** the provider setup server, `http_port` and `pact_proxy_port` are three different ports

#### Scenario: A port in use is retried
- **WHEN** startup raises `Errno::EADDRINUSE` on the first attempt and succeeds on the second
- **THEN** verification runs on the second attempt with a new set of three distinct ports, and the example passes

#### Scenario: Startup gives up after three attempts
- **WHEN** startup raises `Errno::EADDRINUSE` on every attempt
- **THEN** it makes exactly 3 attempts and then raises `Errno::EADDRINUSE`, so the Functional Test fails and does not hang

#### Scenario: Other startup errors are not retried
- **WHEN** startup raises an error other than `Errno::EADDRINUSE`
- **THEN** it makes exactly 1 attempt and raises that error
