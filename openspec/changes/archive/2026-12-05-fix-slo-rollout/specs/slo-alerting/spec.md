## MODIFIED Requirements

### Requirement: The latency SLO keeps HttpLatencyP95Alarm

`HttpLatencyP95Alarm` SHALL remain the latency SLO alarm, measuring the API
Gateway `Latency` metric with the extended statistic `p95` over all requests.
Its threshold SHALL be the literal number `300` written on the alarm, equal to the
`latency_p95` objective in `docs/slos.yaml`. The template SHALL NOT define a
parameter for the threshold, because a deploy to an existing stack keeps the previous
value of a parameter and would leave the old threshold in place. The alarm SHALL keep
`PagingTopic` as its alarm and OK action.

#### Scenario: Threshold equals the objective

- **WHEN** the template is parsed
- **THEN** `HttpLatencyP95Alarm` measures `AWS/ApiGateway` `Latency` with extended statistic `p95` and its `Threshold` is the number `300`, not a reference, equal to the value in `docs/slos.yaml`

#### Scenario: The template has no latency threshold parameter

- **WHEN** the template is parsed
- **THEN** its `Parameters` have no `Latencyp95ThresholdMs`, so a deploy to an existing stack cannot keep an older threshold

#### Scenario: The latency alarm still notifies PagingTopic

- **WHEN** the template is parsed
- **THEN** `HttpLatencyP95Alarm` lists `PagingTopic` as its alarm action and as its OK action
