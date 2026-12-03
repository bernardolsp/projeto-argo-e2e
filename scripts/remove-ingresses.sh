#!/usr/bin/env bash
# O OpenTofu já removeu os ApplicationSets. Deixe o operador excluir os proxies antes do nó.
set -euo pipefail
cd "$(dirname "$0")/.."
k=(kubectl --kubeconfig infra/kubeconfig)
if [[ -z "$("${k[@]}" -n tailscale get deploy operator --ignore-not-found -o name)" ]]; then
  exit 0
fi
"${k[@]}" -n argocd annotate application infra argocd.argoproj.io/skip-reconcile=true --overwrite
"${k[@]}" -n argocd delete ingress applicationset-webhook --ignore-not-found --timeout=3m
for ns in $("${k[@]}" get ns -o jsonpath='{.items[*].metadata.name}'); do
  if [[ "$ns" == demo || "$ns" =~ ^demo-pr-[0-9]+$ ]]; then
    "${k[@]}" -n "$ns" delete ingress demo --ignore-not-found --timeout=3m
  fi
done
