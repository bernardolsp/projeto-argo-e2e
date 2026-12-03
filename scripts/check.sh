#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
k=(kubectl --kubeconfig infra/kubeconfig -n argocd)
for app in infra argo-rollouts victoria demo; do
  "${k[@]}" wait --for=create "application/$app" --timeout=5m
  "${k[@]}" wait --for=jsonpath='{.status.sync.status}'=Synced "application/$app" --timeout=8m
  "${k[@]}" wait --for=jsonpath='{.status.health.status}'=Healthy "application/$app" --timeout=8m
done
for appset in stable previews; do
  "${k[@]}" wait --for=condition=ResourcesUpToDate "applicationset/$appset" --timeout=4m
done
"${k[@]}" get applications,applicationsets
