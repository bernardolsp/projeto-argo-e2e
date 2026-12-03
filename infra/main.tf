terraform {
  required_version = ">= 1.8.0"
  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "0.13.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "2.17.0"
    }
  }
}

variable "owner" {
  type        = string
  description = "Usuário ou organização que hospeda o repositório do aluno."
}
variable "repo" {
  type    = string
  default = "projeto-argo-e2e"
}
variable "branch" {
  type    = string
  default = "main"
}
variable "funnel" {
  type    = bool
  default = false
}
variable "tailscale_operator" {
  type    = bool
  default = false
}
variable "github_token_secret" {
  type    = string
  default = ""
}

resource "kind_cluster" "lab" {
  name            = "end-to-end-argo"
  node_image      = "kindest/node:v1.33.1"
  wait_for_ready  = true
  kubeconfig_path = abspath("${path.module}/kubeconfig")
}

provider "helm" {
  kubernetes {
    host                   = kind_cluster.lab.endpoint
    client_certificate     = kind_cluster.lab.client_certificate
    client_key             = kind_cluster.lab.client_key
    cluster_ca_certificate = kind_cluster.lab.cluster_ca_certificate
  }
}

resource "terraform_data" "demo_image" {
  triggers_replace = concat(
    [kind_cluster.lab.endpoint, yamldecode(file("${path.module}/../apps/demo/values.yaml")).imageTag, filesha256("${path.module}/../scripts/load-image.sh")],
    [for f in sort(tolist(fileset("${path.module}/../app", "*"))) : filesha256("${path.module}/../app/${f}")]
  )
  lifecycle {
    replace_triggered_by = [kind_cluster.lab]
  }
  provisioner "local-exec" {
    command     = "../scripts/load-image.sh end-to-end-argo"
    environment = { DEMO_IMAGE_TAG = yamldecode(file("${path.module}/../apps/demo/values.yaml")).imageTag }
  }
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "9.5.1"
  timeout          = 600
  values = [yamlencode({
    dex           = { enabled = false }
    notifications = { enabled = false }
  })]
}

resource "helm_release" "infra" {
  name       = "infra"
  namespace  = helm_release.argocd.namespace
  chart      = "${path.module}/seed"
  depends_on = [terraform_data.demo_image]
  values = [yamlencode({
    owner             = var.owner
    repo              = var.repo
    branch            = var.branch
    funnel            = var.funnel
    githubTokenSecret = var.github_token_secret
    tailscaleOperator = var.tailscale_operator || var.funnel
  })]
}
