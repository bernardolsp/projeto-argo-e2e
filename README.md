# End-to-end Argo

Laboratório local de GitOps para acompanhar uma alteração desde o pull request até a promoção ou interrupção de um canário. Um nó kind executa Argo CD, Argo Rollouts, a aplicação Go dos treinamentos e uma instância de VictoriaMetrics com VMUI. O acesso público é opcional via Tailscale Funnel.

## Subir o laboratório

Faça um fork público para os exercícios com PR e clone o seu fork. Na raiz do clone, instale OpenTofu, kind e kubectl. O runtime usado na aula é Podman com cgroups v2 em Linux. No macOS, inicie a máquina virtual do Podman antes de criar o cluster.

```bash
brew install opentofu kind kubernetes-cli
export KIND_EXPERIMENTAL_PROVIDER=podman
podman info
# Obtém owner e nome do origin (HTTPS ou SSH) do clone atual.
slug=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
cat > infra/terraform.tfvars <<VARS
owner  = "${slug%/*}"
repo   = "${slug##*/}"
branch = "main"
VARS
tofu -chdir=infra init
tofu -chdir=infra apply
export KUBECONFIG="$PWD/infra/kubeconfig"
./scripts/check.sh
```

O recurso `kind_cluster.lab` provisiona o nó Kubernetes. O kubelet baixa a imagem pública do app no Docker Hub. O OpenTofu instala o Argo CD por Helm e registra a Application raiz `infra`. Essa Application lê o chart `bootstrap/` do Git e reconcilia o AppProject, os dois ApplicationSets e as Applications de Argo Rollouts e VictoriaMetrics. As alterações de plataforma passam pela branch principal. O estado local do OpenTofu e o kubeconfig ficam em `infra/`, fora do Git. Preserve-os até o encerramento do laboratório.

O bootstrap pode ser reexecutado. O primeiro descobre charts em `apps/*` na branch principal. O projeto permite os destinos `demo` e `demo-pr-*`. Para acrescentar outra aplicação estável, inclua também seu namespace no AppProject. O segundo consulta o GitHub a cada 120 segundos e gera uma Application para cada PR aberto com a label `preview`, apontando para o SHA da cabeça do PR. O acesso anônimo à API pública está sujeito ao limite compartilhado por IP.

Se a API recusar a consulta por limite de requisições, crie um Secret em `argocd` com a chave `token` e um token de leitura de pull requests. Defina `github_token_secret = "nome-do-secret"` em `infra/terraform.tfvars` e execute o apply novamente. A clonagem continua usando o repositório público.

## Fazer a entrega

Use a mesma origem para as branches de aula. Crie a label `preview` no repositório. Abra um PR que altere `version` em `apps/demo/values.yaml` e adicione a label depois de revisar os manifests. Neste exercício a alteração muda a resposta HTTP da imagem publicada por variável de ambiente. Para publicar uma alteração no código Go, autentique o Podman com `podman login docker.io` e use uma tag inédita. Na raiz do clone:

```bash
imagem="docker.io/$(podman login --get-login docker.io)/projeto-argo-e2e:1.1.0"
podman build --platform linux/amd64,linux/arm64 --manifest "$imagem" app
podman manifest push --all "$imagem" "docker://$imagem"
```

Atualize `imageRepository` e `imageTag` em `apps/demo/values.yaml` e faça o push do commit. O Argo CD atualizará o Rollout e o nó baixará a imagem publicada. Mantenha o repositório de imagens público para o pull anônimo do laboratório.

```bash
kubectl -n argocd get applications -w
# Em outro terminal, substitua 7 pelo número do PR.
kubectl -n demo-pr-7 get rollout,rs,analysisruns
kubectl -n demo-pr-7 port-forward svc/demo 8080:80
# Em outro terminal
curl -s http://localhost:8080/api/data
```

A instalação inicial de cada namespace cria a revisão estável diretamente. Para **ver o canário no preview**, aguarde a primeira revisão ficar Healthy e faça outro commit no mesmo PR mudando `version`. Com duas réplicas e peso 50, o Service principal pode encaminhar para ambas. O gerador de tráfego chama o Service do canário a cada segundo. Após 120 segundos, o Rollouts consulta a API Prometheus do VictoriaMetrics três vezes, a intervalos de 20 segundos. Cada amostra exige ao menos dez requisições na janela de um minuto e 95% de sucesso em `/api/data`, filtrando namespace e hash da revisão. Ausência de série ou volume insuficiente impede a promoção.

```bash
kubectl -n demo-pr-7 get rollouts,analysisruns -w
kubectl -n demo-pr-7 describe analysisrun
kubectl -n observability port-forward svc/victoria 8428:8428
```

Abra a VMUI em `http://localhost:8428/vmui/` e execute `sum by (namespace, revision, status) (increase(http_requests_total{endpoint="/api/data"}[1m]))`. Para exercitar a falha, altere também `behavior` para `error-prone` no preview já saudável. Cerca de metade das chamadas receberá HTTP 500. Confira o AnalysisRun Failed e a revisão estável atendendo novamente. Reverta o comportamento para `normal` e use um novo valor de `version` para disparar outra revisão. Faça merge da revisão saudável e acompanhe o mesmo processo em `demo`. Ao fechar o PR ou remover a label, o ApplicationSet remove a Application e seus recursos, incluindo o namespace de preview.

O armazenamento de métricas usa `emptyDir` com retenção de um dia. Recriar o pod Victoria descarta o histórico. Para inspecionar a UI do Argo CD, use `kubectl -n argocd port-forward svc/argocd-server 8443:443`, acesse `https://localhost:8443` como `admin` e obtenha a senha inicial com `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`.

## Publicar com Tailscale Funnel

Habilite MagicDNS e HTTPS na tailnet. Configure os donos de `tag:k8s-operator` e `tag:k8s`, crie as credenciais OAuth conforme o guia do operador e acrescente `{"target":["tag:k8s"],"attr":["funnel"]}` à lista `nodeAttrs` da política. O Funnel publica a aplicação e seus endpoints HTTP na internet. Argo CD e VMUI continuam acessíveis por port-forward. [Instalação do operador](https://tailscale.com/docs/kubernetes-operator/install-operator) e [permissão para Funnel](https://tailscale.com/docs/kubernetes-operator/ingress/expose-workload-to-internet).

```bash
# Bash, com KUBECONFIG apontando para infra/kubeconfig
kubectl create namespace tailscale --dry-run=client -o yaml | kubectl apply -f -
read -rp 'OAuth client ID: ' TS_CLIENT_ID
read -rsp 'OAuth client secret: ' TS_CLIENT_SECRET; echo
kubectl -n tailscale create secret generic operator-oauth \
  --from-file=client_id=<(printf %s "$TS_CLIENT_ID") \
  --from-file=client_secret=<(printf %s "$TS_CLIENT_SECRET") \
  --dry-run=client -o yaml | kubectl apply --server-side -f -
unset TS_CLIENT_ID TS_CLIENT_SECRET
# Acrescente ao infra/terraform.tfvars: tailscale_operator = true e funnel = true
# Use uma linha para cada variável.
tofu -chdir=infra apply
kubectl get ingress -A -w
```

Use HTTPS no hostname da coluna ADDRESS. Cada ambiente recebe um hostname próprio, como `argo-demo-pr-7` dentro do domínio da tailnet. Use uma instância do laboratório por tailnet com esses nomes. Para retirar os ingressos públicos, reexecute o bootstrap com `funnel = false` e `tailscale_operator = true` e aguarde a reconciliação.

## Encerrar

Feche os PRs de aula e confirme a remoção das Applications e dos namespaces de preview. Com Funnel, desative-o primeiro e aguarde a remoção dos proxies pelo operador. Para descartar o cluster local, execute `tofu -chdir=infra destroy`. Caso tenha criado credenciais OAuth só para a aula, revogue-as na tailnet.

## Origem dos exercícios

O gerador de PR adapta `descomplicando-gitops-turma-2/day2/pull-request/Applicationset.yaml`. O chart usa o código de `microservicos-argocd-treinamento/rollouts/app-src`. A organização recupera os exemplos Helm da primeira turma e o uso de ApplicationSet do `projeto-final-gitops`, trocando o provisionamento em nuvem pelo kind.
