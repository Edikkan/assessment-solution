#!/usr/bin/env bash
# ════════════════════════════════════════════════════════════════════════════
#  DevOps Assessment — RESILIENT MULTI-NODE AUTOMATED DEPLOY
# ════════════════════════════════════════════════════════════════════════════
set -euo pipefail

CLUSTER_NAME="assessment"
NAMESPACE="assessment"
STRESS_TEST_FILE="stress-test.js"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
die()     { echo -e "${RED}[DIE]${NC}   $*"; exit 1; }

# ── 0. Nuclear Network Reset ────────────────────────────────────────────────
info "Flushing host network state..."
sudo killall k6 kubectl 2>/dev/null || true

# Wipe all iptables to remove stale NAT/NOTRACK rules from previous clusters
sudo iptables -P INPUT ACCEPT
sudo iptables -P FORWARD ACCEPT
sudo iptables -P OUTPUT ACCEPT
sudo iptables -t nat -F
sudo iptables -t mangle -F
sudo iptables -t raw -F
sudo iptables -F
sudo iptables -X

# Clear Docker Bridge and SNAT ports
info "Restarting Docker and cooling down (30s)..."
sudo systemctl restart docker
sleep 30

# ── 1. Recreate Cluster ──────────────────────────────────────────────────────
if k3d cluster list | grep -q "^${CLUSTER_NAME}"; then
    info "Deleting existing cluster..."
    k3d cluster delete "${CLUSTER_NAME}"
fi

info "Creating 3-Agent Cluster..."
k3d cluster create "${CLUSTER_NAME}" \
    --agents 3 \
    --port "8000:30000@agent:*" \
    --port "80:80@loadbalancer"

kubectl config use-context "k3d-${CLUSTER_NAME}"

# ── 2. Build & Deploy ────────────────────────────────────────────────────────
info "Building and Importing Images..."
docker build -t "assessment/app-python:latest" ./app-python/
docker build -t "assessment/worker:latest" ./worker/
k3d image import "assessment/app-python:latest" "assessment/worker:latest" --cluster "${CLUSTER_NAME}"

info "Deploying Infrastructure..."
kubectl apply -f k8s/base/namespace.yaml
kubectl apply -f k8s/mongodb/
kubectl apply -f k8s/redis/
kubectl rollout status deployment/mongo -n "${NAMESPACE}" --timeout=120s

info "Deploying App + Worker (Scaled to 6x6)..."
kubectl apply -f k8s/worker/
kubectl apply -f k8s/app/combined-app.yaml

kubectl rollout status deployment/app-python -n "${NAMESPACE}" --timeout=120s
kubectl rollout status deployment/worker -n "${NAMESPACE}" --timeout=120s

# ── 3. Resilient Deep Stabilization ─────────────────────────────────────────

info "Entering Deep Stabilization Loop (Wait for k3d-proxy)..."
sleep 45 

TARGET_URL="http://localhost:8000"
sed -i "s|http://.*:[0-9]*|${TARGET_URL}|" "$STRESS_TEST_FILE"

COUNT=0
ATTEMPTS=0
MAX_ATTEMPTS=40

info "Verifying 10 consecutive 200 OKs..."
while [ $COUNT -lt 10 ] && [ $ATTEMPTS -lt $MAX_ATTEMPTS ]; do
  ATTEMPTS=$((ATTEMPTS + 1))
  
  # The '|| echo 000' ensures 'set -e' doesn't kill the script on a failed curl
  STATUS=$(curl -s -o /dev/null -H "Connection: close" -w "%{http_code}" --connect-timeout 3 "${TARGET_URL}/api/data" || echo "000")
  
  if [ "$STATUS" -eq 200 ]; then
    COUNT=$((COUNT + 1))
    echo -ne "  ${GREEN}✔${NC} Check $COUNT/10 (Attempt $ATTEMPTS)\r"
  else
    if [ $COUNT -gt 0 ]; then
        echo -e "\n  ${RED}✘${NC} Flaky connection ($STATUS). Resetting counter..."
    fi
    COUNT=0
  fi
  sleep 2
done
echo -e "\n"

if [ $COUNT -lt 10 ]; then
    die "System failed to stabilize. Check pod logs for connection errors."
fi

# ── 4. Execution ─────────────────────────────────────────────────────────────
success "Infrastructure is cold, clean, and stable."
echo -e "${YELLOW}🚀 Launching k6 Spike Test...${NC}"
k6 run "$STRESS_TEST_FILE"

