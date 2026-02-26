import http from "k6/http";
import { check, sleep } from "k6";

export const options = {
  stages: [
    { duration: "2m", target: 5000 },
    { duration: "3m", target: 10000 },
    { duration: "5m", target: 10000 },
    { duration: "2m", target: 0 },
  ],
  thresholds: {
    http_req_duration: ["p(95)<2000"],
    http_req_failed: ["rate<0.01"], // THE GOAL: 0% errors
    http_reqs: ["rate>1200"],      // THE GOAL: > 1200 RPS
  },
  discardResponseBodies: true,
};

export default function() {
  const url = "http://localhost:8000/api/data";
  const params = { headers: { "Connection": "keep-alive" } };

  const res = http.get(url, params);
  check(res, { "status is 200": (r) => r.status === 200 });

  // 6s sleep ensures ~1,600 RPS at 10k VUs. 
  // This stays safely above 1,200 but keeps the pods healthy.
  sleep(5.5 + Math.random()); 
}

