# A Application raiz é assíncrona. Aguarde as filhas antes de instalar os conjuntos.
resource "terraform_data" "infra_ready" {
  depends_on = [helm_release.infra_app_of_apps]
  lifecycle {
    replace_triggered_by = [kind_cluster.lab]
  }

  provisioner "local-exec" {
    command = <<-SH
      set -eu
      export KUBECONFIG=./kubeconfig
      kubectl -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced application/infra --timeout=12m
      kubectl -n argocd wait --for=jsonpath='{.status.health.status}'=Healthy application/infra --timeout=12m
    SH
  }
}

resource "helm_release" "applicationset" {
  depends_on = [terraform_data.infra_ready]
  for_each   = toset(["stable", "previews"])
  name       = each.key
  namespace  = helm_release.infra_app_of_apps.namespace
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"

  values = [templatefile("${path.module}/applicationsets/${each.key}.yaml.tftpl", {
    owner               = var.owner
    repo                = var.repo
    repo_url            = "https://github.com/${var.owner}/${var.repo}.git"
    branch              = var.branch
    webhook             = var.webhook
    funnel              = var.funnel
    github_token_secret = var.github_token_secret
  })]
}
