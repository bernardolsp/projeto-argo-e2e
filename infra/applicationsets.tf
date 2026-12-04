# A Application raiz é assíncrona. Aguarde o Deployment criado pela filha tailscale.
resource "terraform_data" "tailscale_ready" {
  count      = local.tailscale_enabled ? 1 : 0
  depends_on = [helm_release.infra_app_of_apps]
  lifecycle {
    replace_triggered_by = [kind_cluster.lab]
  }

  provisioner "local-exec" {
    command = <<-SH
      set -eu
      export KUBECONFIG=./kubeconfig
      kubectl -n tailscale wait --for=create deployment/operator --timeout=5m
      kubectl -n tailscale rollout status deployment/operator --timeout=5m
    SH
  }
}

resource "helm_release" "applicationset" {
  depends_on = [terraform_data.tailscale_ready]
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
