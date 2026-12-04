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
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        project    = "default"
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
              victoriaIngress = { enabled = var.funnel }
              argocdIngress   = { enabled = var.funnel }
              rolloutsIngress = { enabled = var.funnel }
              owner           = var.owner
              repo            = var.repo
              branch          = var.branch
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

  # Helm inicia a exclusão dos conjuntos. As Applications finalizam a limpeza em seguida.
  provisioner "local-exec" {
    when    = destroy
    command = <<-SH
      set -eu
      export KUBECONFIG=./kubeconfig
      kubectl -n argocd wait --for=delete applications -l app.kubernetes.io/part-of=argo-e2e-workloads --timeout=5m
      kubectl -n argocd wait --for=delete ingress/applicationset-webhook --timeout=5m
    SH
  }
}
