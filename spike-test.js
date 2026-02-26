import http from "k6/http";
import { check } from "k6";
import { Rate, Trend } from "k6/metrics";

const errorRate = new Rate("error_rate");
const responseTrend = new Trend("response_time_ms", true);

export const options = {
  stages: [
    { duration: "3m", target: 3000 },  // Ramp to 5k
    { duration: "3m", target: 10000 }, // Ramp to 10k VUs
    { duration: "5m", target: 10000 }, // Stay at 10k VUs (The Hammer Phase)
    { duration: "2m", target: 0 },     // Ramp down
  ],

  thresholds: {
    http_req_duration: ["p(95)<2000"],
    http_req_failed: ["rate<0.01"],
    // Custom threshold to ensure we stay above 1000 RPS
    http_reqs: ["rate>1000"], 
  },

  // Ensure we don't drop connections during the massive spike
  batch: 15,
  batchPerHost: 15,
};

export default function() {
  const params = {
    headers: { 
      "Accept": "application/json",
      "Connection": "keep-alive" // Keep-alive is better for 10k VU sustained load
    },
    timeout: "10s",
  };

  const res = http.get("http://localhost:8000/api/data", params);

  const ok = check(res, {
    "status is 200": (r) => r.status === 200,
  });

  responseTrend.add(res.timings.duration);
  errorRate.add(!ok);

  // REMOVED SLEEP: This forces the 10,000 VUs to cycle as fast as the 
  // cluster can handle, ensuring the >1000 RPS target is smashed.
}

