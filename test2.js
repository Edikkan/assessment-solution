import http from "k6/http"; // This was the missing piece!
import { check, sleep } from "k6";

export const options = {
  stages: [
    { duration: "3m", target: 5000 },  
    { duration: "4m", target: 10000 }, 
    { duration: "5m", target: 10000 }, 
    { duration: "2m", target: 0 },
  ],

  // Bypasses Azure 'EOF' by closing sockets after every request
  noConnectionReuse: true,

  thresholds: {
    http_req_duration: ["p(95)<2000"],
    http_req_failed: ["rate<0.01"], 
    http_reqs: ["rate>1200"],
  },

  discardResponseBodies: true,
};

export default function() {
  const url = "http://localhost:8000/api/data";
  
  const params = {
    headers: { 
      "Accept": "application/json",
      "Connection": "close" 
    },
    timeout: "12s", 
  };

  const res = http.get(url, params);

  check(res, {
    "status is 200": (r) => r.status === 200,
  });

  // Balanced pacing for 10k VUs
  sleep(3.0 + Math.random() * 1.0); 
}

