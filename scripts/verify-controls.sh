#!/usr/bin/env bash
set -euo pipefail

echo "[1/3] Checking Kyverno ClusterPolicies..."
kubectl get clusterpolicy --no-headers | awk '{print $1, $2, $3}'

echo "[2/3] Verifying bad-pod.yaml is rejected by admission control..."
if kubectl apply --dry-run=server -f manifests/bad-pod.yaml >/dev/null 2>&1; then
  echo "FAIL: bad-pod.yaml was unexpectedly accepted"
  exit 1
else
  echo "PASS: bad-pod.yaml rejected"
fi

echo "[3/3] Checking NetworkPolicies and Trivy reports in lab-workloads..."
kubectl get networkpolicy -n lab-workloads
kubectl get configauditreports -n lab-workloads --no-headers | wc -l
