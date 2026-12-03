#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
k=(kubectl --kubeconfig infra/kubeconfig -n argocd)
read_key() {
  "${k[@]}" get secret argocd-secret -o 'jsonpath={.data.webhook\.github\.secret}'
}
case "${1:-}" in
  prepare)
    if [[ -z "$(read_key)" ]]; then
      python3 -c 'import json,secrets,os;print(json.dumps({"stringData":{"webhook.github.secret":(os.getenv("ARGO_WEBHOOK_SECRET") or secrets.token_hex(32))}}))' |
        "${k[@]}" patch secret argocd-secret --type=merge --patch-file=/dev/stdin
    fi
    "${k[@]}" rollout restart deployment/argocd-applicationset-controller
    "${k[@]}" rollout status deployment/argocd-applicationset-controller --timeout=3m
    ;;
  register)
    : "${GITHUB_REPOSITORY:?Informe owner/repo do laboratório}"
    "${k[@]}" wait --for=create ingress/applicationset-webhook --timeout=5m
    "${k[@]}" wait --for=jsonpath='{.status.loadBalancer.ingress[0].hostname}' ingress/applicationset-webhook --timeout=5m
    hostname=$("${k[@]}" get ingress applicationset-webhook -o 'jsonpath={.status.loadBalancer.ingress[0].hostname}')
    [[ "$hostname" == *.ts.net ]] || { echo "Aguardando hostname do Funnel" >&2; exit 1; }
    url="https://$hostname/api/webhook"
    # O Funnel pode anunciar DNS enquanto o primeiro certificado ainda está sendo emitido.
    ready=false
    for attempt in {1..30}; do
      if [[ "$(curl -s -o /dev/null --max-time 5 -w '%{http_code}' "$url")" == 400 ]]; then
        ready=true
        break
      fi
      sleep 2
    done
    [[ "$ready" == true ]] || { echo "O receptor ainda não respondeu via HTTPS" >&2; exit 1; }
    hooks="repos/$GITHUB_REPOSITORY/hooks"
    id=$(gh api --paginate "$hooks" | jq -r --arg url "$url" '.[] | select(.config.url==$url) | .id')
    method=POST
    if [[ -n "$id" ]]; then method=PATCH; hooks="$hooks/$id"; fi
    read_key | python3 -c '
import base64,json,sys
key=base64.b64decode(sys.stdin.read()).decode()
if not key: sys.exit("Execute prepare primeiro")
print(json.dumps(dict(name="web",active=True,events=["push","pull_request"],
    config=dict(url=sys.argv[1],content_type="json",insecure_ssl="0",secret=key))))' "$url" |
      gh api --method "$method" "$hooks" --input - --jq '{id,active,events,url:.config.url}'
    ;;
  *) echo "Uso: $0 prepare|register" >&2; exit 2 ;;
esac
