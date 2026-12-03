#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -f .env ]]; then
  source .env
fi
k=(kubectl --kubeconfig infra/kubeconfig)
if [[ "$TAILSCALE_ENABLED" == true ]]; then
  : "${TS_CLIENT_ID:?Informe TS_CLIENT_ID no .env}"
  : "${TS_CLIENT_SECRET:?Informe TS_CLIENT_SECRET no .env}"
  "${k[@]}" create namespace tailscale --dry-run=client -o yaml | "${k[@]}" apply -f -
  "${k[@]}" -n tailscale create secret generic operator-oauth \
    --from-file=client_id=<(printf %s "$TS_CLIENT_ID") \
    --from-file=client_secret=<(printf %s "$TS_CLIENT_SECRET") \
    --dry-run=client -o yaml | "${k[@]}" apply --server-side -f -
fi
if [[ -n "$GITHUB_TOKEN_SECRET" ]]; then
  : "${GITHUB_PR_READ_TOKEN:?Informe GITHUB_PR_READ_TOKEN no .env}"
  "${k[@]}" -n argocd create secret generic "$GITHUB_TOKEN_SECRET" \
    --from-file=token=<(printf %s "$GITHUB_PR_READ_TOKEN") --dry-run=client -o yaml |
    "${k[@]}" apply --server-side -f -
fi
if [[ "$WEBHOOK_ENABLED" == true ]]; then
  export ARGO_WEBHOOK_SECRET
  scripts/webhook.sh prepare
fi
