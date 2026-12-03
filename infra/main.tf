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
variable "webhook" {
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
  node_image      = "kindest/node:v1.34.11@sha256:44e222ee2132dab25ff87301682f89eb82c7880ea3a1bf543bfe9708fd08d67d"
  wait_for_ready  = true
  kubeconfig_path = abspath("${path.module}/kubeconfig")
  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"
    # O kube-proxy precisa de privilégios de rede, mas o nó não precisa dos dispositivos USB do host.
    containerd_config_patches = [<<-TOML
      [plugins."io.containerd.cri.v1.runtime".containerd.runtimes.runc]
        privileged_without_host_devices = true
    TOML
    ]
    node {
      role = "control-plane"
    }
  }
}

provider "helm" {
  kubernetes {
    host                   = kind_cluster.lab.endpoint
    client_certificate     = kind_cluster.lab.client_certificate
    client_key             = kind_cluster.lab.client_key
    cluster_ca_certificate = kind_cluster.lab.cluster_ca_certificate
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
  depends_on = [terraform_data.credentials]
  provisioner "local-exec" {
    when    = destroy
    command = "../scripts/remove-ingresses.sh"
  }
  name      = "infra"
  namespace = helm_release.argocd.namespace
  chart     = "${path.module}/seed"
  values = [yamlencode({
    owner             = var.owner
    repo              = var.repo
    branch            = var.branch
    webhook           = var.webhook
    tailscaleOperator = local.tailscale_enabled
  })]
}
