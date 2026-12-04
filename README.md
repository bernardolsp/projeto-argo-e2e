# End-to-end Argo

Neste laboratório, você altera um app Go e acompanha a entrega até o Kubernetes. Cada pull request (PR) pode ter um ambiente temporário, chamado preview. Depois do merge, o Argo Rollouts testa a nova revisão com parte do tráfego. Esse teste é o canário.

## Criar o cluster local

Crie um fork público deste repositório no GitHub. Clone o fork e abra um terminal na raiz do clone. No Linux, use Podman com cgroups v2. No macOS, inicie a máquina virtual do Podman antes de criar o cluster.

Instale as ferramentas e confira se o Podman responde.

```bash
brew install opentofu kind kubernetes-cli
export KIND_EXPERIMENTAL_PROVIDER=podman
podman info
```

Configure o OpenTofu para usar o seu fork. O comando lê o proprietário e o nome do repositório a partir de `origin`.

```bash
slug=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
cat > infra/terraform.tfvars <<VARS
owner  = "${slug%/*}"
repo   = "${slug##*/}"
branch = "main"
VARS
```

Crie o cluster e confira a instalação.

```bash
tofu -chdir=infra init
tofu -chdir=infra apply
export KUBECONFIG="$PWD/infra/kubeconfig"
./scripts/check.sh
```

O recurso `kind_cluster.lab` cria um nó Kubernetes. O OpenTofu instala o Argo CD com Helm e registra a Application `infra`. A lista `childApplications` em [app_of_apps.tf](infra/app_of_apps.tf) define as filhas. A Application `infra` lê o chart `bootstrap/` na branch principal. Ela cria as Applications filhas que instalam os componentes da plataforma. O Argo CD chama esse padrão de *App of Apps*.

```text
infra
├── argo-rollouts   → controlador de canários
├── victoria        → VictoriaMetrics
└── tailscale       → operador Tailscale (opcional)
```

Se `funnel`, `webhook` ou `tailscale_operator` estiver ativo, o OpenTofu habilita a filha `tailscale`. Cada filha instala o chart oficial do componente. O nó baixa a imagem pública do app no Docker Hub.

O OpenTofu instala primeiro o controlador do Argo CD, que executa as *sync waves* (ondas de sincronização). A Application `infra` aguarda a saúde de cada onda antes de iniciar a próxima.

| Onda | O que fica disponível |
|---|---|
| `-1` | Operador Tailscale, quando habilitado |
| `0` | Argo Rollouts e VictoriaMetrics em paralelo. Com Funnel, as interfaces do Argo CD, Rollouts e VictoriaMetrics |

Com `funnel = true`, as três interfaces têm HTTPS público. O Argo CD exige login. Qualquer pessoa com acesso ao endereço do Rollouts pode consultar os rollouts em modo de leitura. Abra `/vmui/` no endereço do VictoriaMetrics para consultar as métricas. Consulte os nomes completos na coluna `ADDRESS` de `kubectl get ingress -A`.

O OpenTofu instala o AppProject e os ApplicationSets pelo Helm. Cada conjunto tem uma release do chart oficial `argocd-apps`, definida em [applicationsets.tf](infra/applicationsets.tf). O controlador do Argo CD usa esses conjuntos para criar Applications.

| ApplicationSet | Origem | Destino |
|---|---|---|
| `stable` | Charts em `apps/*` na branch principal | Ambiente estável, no namespace `demo` |
| `previews` | Último commit de cada PR aberto com a label `preview` | Um namespace por PR, como `demo-pr-7` |

O AppProject permite os namespaces `demo` e `demo-pr-*`. Se adicionar outro app estável, inclua o namespace dele no AppProject. Guarde o estado do OpenTofu e o kubeconfig em `infra/` até encerrar o laboratório. O Git ignora esses arquivos.

## Publicar a imagem de um PR

No fork, habilite o GitHub Actions e crie a label `preview`. Configure os dois campos nas configurações de Actions do repositório.

| Campo | Tipo | Valor |
|---|---|---|
| `DOCKERHUB_USERNAME` | Variável | Seu usuário do Docker Hub |
| `DOCKERHUB_TOKEN` | Secret | Token com permissão de escrita no repositório público de imagens |

1. Crie uma branch no fork.
2. Altere a resposta de `/api/data` em `app/main.go`.
3. Faça commit e envie a branch ao GitHub.
4. Abra um PR pronto para revisão no próprio fork.
5. Na aba Actions, abra a execução de `Entrega do app`.

O workflow executa `go vet` e `go test`. Depois, publica a imagem para Linux AMD64 e ARM64 em `docker.io/<DOCKERHUB_USERNAME>/projeto-argo-e2e`, com a tag `sha-<commit>`. O runner inicia a imagem pelo digest, o identificador exato do conteúdo, e testa `/health` e `/api/data`.

O workflow grava o repositório da imagem, a tag e o digest em `apps/demo/values.yaml`. Ele envia esse commit à branch do PR e adiciona a label `preview`. O ApplicationSet usa o SHA do novo commit para criar o preview. Cada novo push do aluno repete a entrega.

## Testar o preview e o canário

Acompanhe a criação da Application. Nos comandos abaixo, substitua `7` pelo número do seu PR. Em cada terminal, configure `KUBECONFIG` como na instalação.

```bash
kubectl -n argocd get applications -w
# Em outro terminal, substitua 7 pelo número do PR.
kubectl -n demo-pr-7 get rollout,rs,analysisruns
kubectl -n demo-pr-7 port-forward svc/demo 8080:80
# Em outro terminal
curl -s http://localhost:8080/api/data
```

A primeira instalação cria a revisão estável do preview. Quando a Application indicar `Healthy`, atualize sua branch local com o commit do workflow. Altere `version` em `apps/demo/values.yaml` e envie outro commit ao mesmo PR.

O Rollout usa duas réplicas. No passo de 50%, o Service principal encaminha tráfego para as duas revisões. O gerador de tráfego também envia uma chamada por segundo ao canário.

Após 120 segundos, o Rollouts consulta o VictoriaMetrics três vezes, com 20 segundos entre as medições. Cada consulta considera o namespace e o hash da revisão. A promoção exige dez ou mais chamadas a `/api/data` no último minuto e pelo menos 95% de sucesso em cada medição. Se faltarem dados ou chamadas, o Rollouts interrompe a promoção.

Acompanhe o resultado no recurso `AnalysisRun`. Use outro terminal para consultar as métricas.

```bash
kubectl -n demo-pr-7 get rollouts,analysisruns -w
kubectl -n demo-pr-7 describe analysisrun
kubectl -n observability port-forward svc/victoria-metrics 8428:8428
```

Abra a VMUI em `http://localhost:8428/vmui/`. Para ver as chamadas por namespace, revisão e código HTTP, execute esta consulta:

```promql
sum by (namespace, revision, status) (increase(http_requests_total{endpoint="/api/data"}[1m]))
```

Para testar uma falha no preview:

1. Com o preview saudável, altere `behavior` para `error-prone` e envie o commit.
2. Confira o resultado `Failed` no AnalysisRun. Cerca de metade das chamadas recebe HTTP 500.
3. Confira se a revisão estável voltou a atender.
4. Restaure `behavior` para `normal` e escolha um novo valor de `version`.
5. Envie o commit e aguarde o canário ficar saudável.

Para promover a imagem, faça merge do PR com o commit de digest gerado pelo workflow. A Application `demo` usa o mesmo digest do preview e inicia sua própria análise. Ao fechar o PR ou remover a label, o ApplicationSet remove a Application temporária, seus recursos e o namespace.

O Argo CD instala o chart oficial `victoria-metrics-single` com os valores de `platform/victoria/values.yaml`. O VictoriaMetrics guarda as métricas por um dia em um volume `emptyDir`. Se o Kubernetes substituir o pod, o volume perde o histórico.

Para abrir a interface do Argo CD, execute `kubectl -n argocd port-forward svc/argocd-server 8443:443`. Acesse `https://localhost:8443` com o usuário `admin`. Em outro terminal, obtenha a senha inicial com `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`.

## Publicar o app com Tailscale Funnel

Use o Funnel se quiser acessar o app pela internet com HTTPS. Cada ambiente recebe um endereço próprio na sua rede Tailscale, a tailnet. Use uma instância do laboratório por tailnet para evitar nomes repetidos. As interfaces do Argo CD e da VMUI continuam disponíveis por `port-forward`.

1. Habilite MagicDNS e HTTPS na tailnet.
2. Configure os donos de `tag:k8s-operator` e `tag:k8s`.
3. Permita que `tag:k8s-operator` atribua `tag:argo-demo`.
4. Acrescente `{"target":["tag:argo-demo"],"attr":["funnel"]}` à lista `nodeAttrs` da política.
5. Crie um cliente OAuth para o operador. Consulte os escopos no [guia de instalação](https://tailscale.com/docs/kubernetes-operator/install-operator) e as [permissões do Funnel](https://tailscale.com/docs/kubernetes-operator/ingress/expose-workload-to-internet).

Guarde `TS_CLIENT_ID` e `TS_CLIENT_SECRET` no arquivo `.env` da raiz do clone. Use o formato `NOME=valor` do Bash e permissão `0600`. O Git ignora esse arquivo. Durante o bootstrap, o OpenTofu chama `scripts/restore-secrets.sh`. O script lê o arquivo e cria o Secret `operator-oauth` no namespace `tailscale`. A Application filha `tailscale` instala o operador, que usa esse Secret.

Em `infra/terraform.tfvars`, defina `funnel = true`. Aplique a configuração e aguarde o endereço público.

```bash
tofu -chdir=infra apply
kubectl get ingress -A -w
```

Na coluna `ADDRESS`, copie o nome do ambiente, como `demo-app` para o estável ou `argo-demo-pr-7` para o preview, seguido do domínio da tailnet. Abra `https://<endereço>/api/data`. Na primeira publicação, o DNS e o certificado HTTPS podem levar alguns instantes.

## Receber eventos do GitHub

O OpenTofu espera a Application `infra` sincronizar e ficar saudável antes de instalar os ApplicationSets. A release `previews` inclui o Ingress do webhook quando `webhook = true`. Cada ambiente cria seu próprio Ingress pelo chart `apps/demo` quando `funnel = true`.

O webhook envia eventos `push` e `pull_request` ao ApplicationSet. O Ingress tem endereço próprio e encaminha `/api/webhook` para `argocd-applicationset-controller:7000`. O parâmetro `webhook` controla esse endereço. O parâmetro `funnel` controla os endereços dos apps.

Configure o OAuth do operador conforme a seção anterior. Permita que `tag:k8s-operator` atribua `tag:argo-webhook`. Na política da tailnet, conceda o atributo `funnel` a `tag:argo-webhook`.

Autentique a CLI `gh` com acesso aos webhooks do fork. Defina `webhook = true` em `infra/terraform.tfvars`. Execute `tofu -chdir=infra apply`. O OpenTofu configura a chave HMAC no Argo CD, aguarda o hostname do Ingress e registra ou atualiza o webhook no GitHub. Depois, testa o receptor. Se o certificado estiver pendente, o cadastro continua válido.

Se o log do proxy mostrar `acme:error:rateLimited`, mantenha o cluster ligado até o horário `retry after`. O proxy volta a pedir o certificado. Enquanto isso, o gerador de previews consulta o GitHub a cada 120 segundos. Para confirmar a entrega, abra **Settings → Webhooks → Recent deliveries** no GitHub. Reenvie um evento e confira o HTTP 200.

No GitHub, abra Settings → Webhooks → Recent deliveries e confira o código HTTP 200. O ApplicationSet também consulta a API a cada 120 segundos. Para autenticar essas consultas, guarde o token de leitura em `GITHUB_PR_READ_TOKEN` no `.env`. Defina `github_token_secret = "github-pr-reader"` em `infra/terraform.tfvars` e execute o apply.

## Encerrar o laboratório

Feche os PRs de aula e confira a remoção dos previews. Para excluir o cluster, execute `tofu -chdir=infra destroy`. O operador remove os ingressos públicos antes da exclusão do nó. A exclusão descarta as métricas locais.

Para repetir a aula, mantenha o fork, as credenciais, `.env` e `infra/terraform.tfvars`. Execute `tofu -chdir=infra apply` e `./scripts/check.sh`. O apply reinstala os conjuntos `stable` e `previews` e registra o webhook quando habilitado. Ao encerrar o laboratório definitivamente, remova o webhook no GitHub e revogue as credenciais exclusivas da aula.

## Material de origem

O gerador de PR adapta `descomplicando-gitops-turma-2/day2/pull-request/Applicationset.yaml`. O código do app vem de `microservicos-argocd-treinamento/rollouts/app-src`. O laboratório reúne os exemplos Helm da primeira turma e o ApplicationSet de `projeto-final-gitops` em um cluster kind local.
