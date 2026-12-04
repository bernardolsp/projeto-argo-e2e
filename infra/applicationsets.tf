resource "helm_release" "applicationset" {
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
    funnel              = var.funnel
    github_token_secret = var.github_token_secret
  })]
}
