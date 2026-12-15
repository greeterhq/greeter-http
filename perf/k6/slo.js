// SLO load test for the stage stack (run by the k6 job of .github/workflows/cd.yml).
//
// The thresholds come from slos.json, which bin/slo-export generates from the
// SLO file in docs/; no objective number is written in this file. k6 is not asked
// to measure what API Gateway measures: its latency includes the network from the
// runner, so a breach can be network noise (see design.md, Risks).
//
// Environment: GREETER_BASE_URL, the stage base URL (https://...).
import http from 'k6/http';
import { check } from 'k6';
import { Rate } from 'k6/metrics';

const slos = JSON.parse(open('./slos.json'));
const availability = slos.slos.find((slo) => slo.name === 'availability');
const latency = slos.slos.find((slo) => slo.name === 'latency_p95');
const errorBudget = Number((1 - availability.objective).toFixed(6));

// A 4xx is a good event for the availability SLO; only a 5xx counts here.
http.setResponseCallback(http.expectedStatuses({ min: 200, max: 499 }));

const serverErrors = new Rate('server_errors');

export const options = {
  scenarios: {
    // Absorbs the cold starts that the deploy just caused; no thresholds.
    warmup: {
      executor: 'per-vu-iterations',
      vus: 2,
      iterations: 5,
      maxDuration: '20s',
      exec: 'greet',
      tags: { phase: 'warmup' },
    },
    // 10 requests per second for 60 seconds, below the route throttle of 25.
    measure: {
      executor: 'constant-arrival-rate',
      rate: 10,
      timeUnit: '1s',
      duration: '60s',
      preAllocatedVUs: 10,
      startTime: '20s',
      exec: 'greet',
      tags: { phase: 'measure' },
    },
  },
  thresholds: {
    'http_req_duration{phase:measure,expected_response:true}': [`p(95)<${latency.objective}`],
    'server_errors{phase:measure}': [`rate<=${errorBudget}`],
    // Fails the run when throttling or a wrong URL leaves nothing measured.
    'checks{phase:measure}': ['rate>0.99'],
  },
};

const headers = {
  'Content-Type': 'application/json',
  'X-Greeter-Synthetic': 'true',
};

export function greet() {
  const base = __ENV.GREETER_BASE_URL.replace(/\/+$/, '');
  const key = crypto.randomUUID();
  const body = JSON.stringify({ name: `Load ${key.slice(0, 8)}` });
  const params = { headers: { ...headers, 'Idempotency-Key': key } };

  const response = http.post(`${base}/greetings`, body, params);

  serverErrors.add(response.status >= 500);
  check(response, { 'greeted (200 or 201)': (r) => r.status === 200 || r.status === 201 });
}
