# Camada 1 (Dev): Cilium, namespaces base, cert-manager, Argo CD e a Application raiz.
# F2: OpenBao (modo dev) e External Secrets. Aplicada pelo `make up` depois da stack cluster.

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
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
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
    # F2: segredos, dados base e identidade (ADR 0003).
    "openbao"          = { allow_apiserver_egress = true } # Kubernetes auth (TokenReview)
    "external-secrets" = { allow_apiserver_egress = true }
    "cnpg-system"      = { allow_apiserver_egress = true, webhook_ports = [9443] }
    "postgres"         = { allow_apiserver_egress = true } # instance manager do CNPG
    "seaweedfs"        = {}
    "keycloak"         = {}
    # F3: catálogo e testes de integração (ADR 0004).
    "polaris"     = {}
    "smoke-tests" = {} # pods efêmeros do make smoke (PyIceberg)
    # F4: engines (ADR 0005). O operador e os jobs ficam em namespaces separados: o operador só
    # tem Role no namespace dos jobs, e o secret do svc-pipeline só existe lá.
    "trino"          = {}
    "spark-operator" = { allow_apiserver_egress = true }
    "spark"          = { allow_apiserver_egress = true } # o driver cria os executors
  }
  gateway_dns = {
    domain  = var.base_domain
    service = "lakehouse-gateway.envoy-gateway-system.svc.cluster.local"
  }
  registry_host   = var.registry_host
  apiserver_cidrs = [var.node_cidr]

  depends_on = [module.cilium]
}

module "cert_manager" {
  source = "../../../modules/cert-manager"

  chart  = local.lock["cert-manager"].chart
  images = local.lock["cert-manager"].images

  depends_on = [module.k8s_base]
}

module "openbao" {
  source = "../../../modules/openbao"

  chart  = local.lock["openbao"].chart
  images = local.lock["openbao"].images

  depends_on = [module.k8s_base]
}

module "external_secrets" {
  source = "../../../modules/external-secrets"

  chart  = local.lock["external-secrets"].chart
  images = local.lock["external-secrets"].images

  depends_on = [module.k8s_base, module.openbao]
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

  # SSO pelo Keycloak (oidc.config escrito pela stack config); sem admin local (SEG-02).
  local_admin_enabled = false
  # CA de Dev (assina o Keycloak) no trust store do argocd-server; o ConfigMap é da stack config.
  extra_ca_configmap = "lakehouse-dev-ca"
  oidc_group_roles = {
    "platform-admin" = "role:admin"
    "data-eng"       = "role:viewer"
  }
  gateway_egress = { namespace = "envoy-gateway-system", port = 10443 }

  # O platform-ingress usa as CRDs do cert-manager; as apps de dados, as do External Secrets.
  depends_on = [module.k8s_base, module.cert_manager, module.external_secrets]
}
