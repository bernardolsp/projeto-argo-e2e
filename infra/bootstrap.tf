locals {
  tailscale_enabled = var.tailscale_operator || var.funnel || var.webhook
}

resource "terraform_data" "credentials" {
  count      = local.tailscale_enabled || var.github_token_secret != "" ? 1 : 0
  depends_on = [helm_release.argocd]
  triggers_replace = [
    local.tailscale_enabled, var.webhook, var.github_token_secret,
    try(filesha256("${path.module}/../.env"), ""),
    filesha256("${path.module}/../scripts/restore-secrets.sh"),
    filesha256("${path.module}/../scripts/webhook.sh")
  ]
  lifecycle {
    replace_triggered_by = [kind_cluster.lab]
  }
  provisioner "local-exec" {
    command = "../scripts/restore-secrets.sh"
    environment = {
      TAILSCALE_ENABLED   = tostring(local.tailscale_enabled)
      WEBHOOK_ENABLED     = tostring(var.webhook)
      GITHUB_TOKEN_SECRET = var.github_token_secret
    }
  }
}

resource "terraform_data" "github_webhook" {
  count            = var.webhook ? 1 : 0
  depends_on       = [helm_release.applicationset]
  triggers_replace = [var.owner, var.repo, terraform_data.credentials[0].id]
  provisioner "local-exec" {
    command     = "../scripts/webhook.sh register"
    environment = { GITHUB_REPOSITORY = "${var.owner}/${var.repo}" }
  }
}
