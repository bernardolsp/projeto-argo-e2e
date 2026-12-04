resource "helm_release" "infra_app_of_apps" {
  depends_on = [terraform_data.credentials]
  name       = "infra"
  namespace  = helm_release.argocd.namespace
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"

  values = [yamlencode({
    applications = {
      infra = {
        project = "default"
        source = {
          repoURL        = "https://github.com/${var.owner}/${var.repo}.git"
          targetRevision = var.branch
          path           = "bootstrap"
          helm = {
            valuesObject = {
              childApplications = concat(
                ["argo-rollouts", "victoria"],
                local.tailscale_enabled ? ["tailscale"] : []
              )
              owner   = var.owner
              repo    = var.repo
              branch  = var.branch
              webhook = var.webhook
            }
          }
        }
        destination = { server = "https://kubernetes.default.svc", namespace = "argocd" }
        syncPolicy  = { automated = { prune = true, selfHeal = true } }
      }
    }
    projects = {
      workloads = yamldecode(templatefile("${path.module}/workloads-project.yaml.tftpl", {
        repo_url = "https://github.com/${var.owner}/${var.repo}.git"
      }))
    }
  })]

  provisioner "local-exec" {
    when    = destroy
    command = "../scripts/remove-ingresses.sh"
  }
}
