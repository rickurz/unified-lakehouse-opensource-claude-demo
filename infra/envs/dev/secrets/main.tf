# Camada 3a (Dev): configuração do OpenBao e geração das credenciais (ADR 0003).
# Separada da stack config porque o Keycloak (configurado lá) só sobe depois de ler daqui a
# senha do banco e a do admin. Nenhuma senha é fixa: todas saem de random_password, ficam no
# state criptografado e no OpenBao, e chegam aos pods por External Secrets (SEG-11).

terraform {
  required_version = "~> 1.12"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.14"
    }
  }

  backend "local" {
    path = "../.state/secrets.tfstate"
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

# Token raiz do modo dev, gerado pela stack bootstrap (módulo openbao).
data "kubernetes_secret_v1" "openbao_root" {
  metadata {
    name      = "openbao-root-token"
    namespace = "openbao"
  }
}

provider "vault" {
  address          = var.openbao_addr
  token            = data.kubernetes_secret_v1.openbao_root.data["token"]
  skip_child_token = true
}

locals {
  demo_users = yamldecode(file("${path.root}/../demo-users.yaml")).users

  # Bancos do Cluster CNPG (chart postgres): um role por serviço.
  db_roles = ["keycloak", "polaris", "superset"]
}

module "openbao_config" {
  source = "../../../modules/openbao-config"

  consumers = {
    argocd    = ["argocd/*"]
    keycloak  = ["keycloak/*", "postgres/roles/keycloak"]
    postgres  = ["postgres/*"]
    seaweedfs = ["seaweedfs/*"]
  }
}

module "storage" {
  source = "../../../modules/seaweedfs-storage"

  kv_mount = module.openbao_config.kv_mount
}

resource "random_password" "db_role" {
  for_each = toset(local.db_roles)

  length  = 32
  special = false
}

resource "vault_kv_secret_v2" "db_role" {
  for_each = toset(local.db_roles)

  mount = module.openbao_config.kv_mount
  name  = "postgres/roles/${each.key}"
  data_json = jsonencode({
    username = each.key
    password = random_password.db_role[each.key].result
  })
}

resource "random_password" "keycloak_admin" {
  length  = 32
  special = false
}

# Admin de bootstrap do Keycloak (master realm): usado só pela stack config (break-glass).
resource "vault_kv_secret_v2" "keycloak_admin" {
  mount = module.openbao_config.kv_mount
  name  = "keycloak/admin"
  data_json = jsonencode({
    username = "lakehouse-admin"
    password = random_password.keycloak_admin.result
  })
}

resource "random_password" "argocd_client" {
  length  = 40
  special = false
}

resource "vault_kv_secret_v2" "argocd_client" {
  mount = module.openbao_config.kv_mount
  name  = "argocd/oidc"
  data_json = jsonencode({
    clientSecret = random_password.argocd_client.result
  })
}

resource "random_password" "demo_user" {
  for_each = local.demo_users

  length           = 20
  special          = true
  override_special = "-_"
}

# Senhas dos usuários de demonstração (PRD, Premissas): exibidas por `make credentials`.
resource "vault_kv_secret_v2" "demo_user" {
  for_each = local.demo_users

  mount = module.openbao_config.kv_mount
  name  = "demo/users/${each.key}"
  data_json = jsonencode({
    username = each.key
    password = random_password.demo_user[each.key].result
    group    = each.value.group
  })
}
