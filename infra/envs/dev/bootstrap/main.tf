# Camada 1 (Dev): Cilium, namespaces base, cert-manager, Argo CD e a Application raiz.
# OpenBao e External Secrets entram aqui na F2. Aplicada pelo `make up` depois da stack cluster.

terraform {
  required_version = "~> 1.12"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
  }

  backend "local" {
    path = "../.state/bootstrap.tfstate"
  }

  encryption {
    key_provider "pbkdf2" "dev" {
      passphrase = var.state_passphrase
    }
    method "aes_gcm" "dev" {
      keys = key_provider.pbkdf2.dev
    }
    state {
      method   = method.aes_gcm.dev
      enforced = true
    }
    plan {
      method   = method.aes_gcm.dev
      enforced = true
    }
  }
}

provider "kubernetes" {
  config_path    = var.kubeconfig_path
  config_context = var.kube_context
}

provider "helm" {
  kubernetes = {
    config_path    = var.kubeconfig_path
    config_context = var.kube_context
  }
}

locals {
  repo_root = abspath("${path.root}/../../../..")
  lock      = yamldecode(file("${local.repo_root}/versions.lock.yaml")).components

  # Origens aceitas pelo AppProject: repositórios de chart dos componentes já fixados.
  chart_repos = sort(distinct([
    for name, c in local.lock : c.chart.repo
    if try(c.pinned, false) && try(c.chart.repo, null) != null
  ]))
}

# Primeiro o CNI: sem ele os nós não ficam Ready e nada mais agenda.
module "cilium" {
  source = "../../../modules/cilium"

  chart           = local.lock["cilium"].chart
  images          = local.lock["cilium"].images
  api_server_host = var.api_server_host
}

module "k8s_base" {
  source = "../../../modules/k8s-base"

  namespaces = {
    "cert-manager"         = { allow_apiserver_egress = true }
    "argocd"               = { allow_apiserver_egress = true }
    "envoy-gateway-system" = { allow_apiserver_egress = true }
  }
  registry_host   = var.registry_host
  apiserver_cidrs = [var.node_cidr]

  depends_on = [module.cilium]
}

module "cert_manager" {
  source = "../../../modules/cert-manager"

  chart           = local.lock["cert-manager"].chart
  images          = local.lock["cert-manager"].images
  apiserver_cidrs = [var.node_cidr]

  depends_on = [module.k8s_base]
}

module "argocd" {
  source = "../../../modules/argocd"

  chart        = local.lock["argo-cd"].chart
  images       = local.lock["argo-cd"].images
  domain       = "argocd.${var.base_domain}"
  git_repo_url = var.git_repo_url
  git_revision = var.git_revision
  profile      = var.profile
  env          = "dev"

  chart_repos            = local.chart_repos
  destination_namespaces = sort(module.k8s_base.namespaces)

  # O platform-ingress (sincronizado pelo Argo CD) usa as CRDs do cert-manager.
  depends_on = [module.k8s_base, module.cert_manager]
}
