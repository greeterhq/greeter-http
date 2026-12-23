## ADDED Requirements

### Requirement: The availability watch accepts at most 3600 seconds

`bin/availability-watch` SHALL accept `max-seconds` only as a whole number from 1 to 3600, given as an Integer or as a string of at most four digits after any leading zeros, with no sign, space, newline or other character. For any other value it SHALL print `availability-watch: base URL must be https:// and max-seconds a whole number from 1 to 3600`, return 2, send no probe and create no output file.

#### Scenario: 3600 is accepted

- **WHEN** the watch runs with `max-seconds` 3600, `"3600"` and `"0003600"`, and with `"0100"`
- **THEN** each of the first three sends its probes, writes the output file and returns 0, and `"0100"` runs for 100 seconds, read as decimal

#### Scenario: Each invalid value is refused with no probe and no output file

- **WHEN** the watch runs with `max-seconds` `0`, `"00"`, `-5`, `"+5"`, `" 5"`, `"5 "`, `"5\n"`, `3601`, `7200`, `"10000"`, `"3600abc"`, `"1e3"`, `"0x10"`, `"1_0"`, `""`, `5.0`, `3600.0`, `nil`, `true`, `10**30` or a string of 400 nines
- **THEN** it prints the fixed message, returns 2, sends no probe and creates no output file
