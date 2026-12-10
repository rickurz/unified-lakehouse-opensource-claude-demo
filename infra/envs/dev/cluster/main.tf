# Camada 0 (Dev): cluster Kind e registro local. Aplicada pelo `make up`.

terraform {
  required_version = "~> 1.12"

  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "~> 0.13.0"
    }
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 4.7"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }

  backend "local" {
    path = "../.state/cluster.tfstate"
  }

  # State e plan criptografados; a passphrase é gerada pelo make up em .state/ (fora do Git).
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

provider "kind" {}
provider "docker" {}
provider "local" {}

locals {
  repo_root = abspath("${path.root}/../../../..")
  lock      = yamldecode(file("${local.repo_root}/versions.lock.yaml")).components
  profile   = yamldecode(file("${local.repo_root}/gitops/profiles/${var.profile}.yaml"))

  image_ref = { for c in ["kind-node", "registry"] : c => "${local.lock[c].images[0].repo}:${local.lock[c].images[0].tag}@${local.lock[c].images[0].digest}" }
}

module "kind_cluster" {
  source = "../../../modules/kind-cluster"

  name            = var.cluster_name
  workers         = local.profile.kind.workers
  node_image      = local.image_ref["kind-node"]
  registry_image  = local.image_ref["registry"]
  http_host_port  = var.http_host_port
  https_host_port = var.https_host_port
  work_dir        = abspath("${path.root}/../.state/work")
}
