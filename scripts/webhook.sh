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
    # O GET sem evento recebe 400 quando a rota alcança o receptor do Argo CD.
    if code=$(curl --silent --show-error --output /dev/null --max-time 8 --write-out '%{http_code}' "$url") && [[ "$code" == 400 ]]; then
      echo "O receptor do Argo CD respondeu pelo Funnel."
    else
      echo "Webhook cadastrado. O teste do receptor retornou HTTP ${code:-000}. Confira o TLS e as entregas no GitHub." >&2
      echo "Proxy: kubectl --kubeconfig infra/kubeconfig -n tailscale logs -l tailscale.com/parent-resource=applicationset-webhook --tail=30" >&2
    fi
    ;;
  *) echo "Uso: $0 prepare|register" >&2; exit 2 ;;
esac
