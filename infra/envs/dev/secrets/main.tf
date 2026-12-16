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
    keycloak  = ["keycloak/admin", "postgres/roles/keycloak"]
    postgres  = ["postgres/*"]
    seaweedfs = ["seaweedfs/s3-config", "seaweedfs/iam-config", "seaweedfs/s3-polaris"]
    # F3 (ADR 0004): o Polaris lê banco, credencial de bootstrap, chave dos tokens internos e a
    # chave S3 (chamador do STS); o smoke lê só os secrets dos clients que usa.
    polaris       = ["polaris/*", "seaweedfs/s3-polaris"]
    "smoke-tests" = ["keycloak/clients/svc-smoke", "keycloak/clients/pyiceberg"]
    # F4 (ADR 0005): o Trino lê o client de login, o service account com que fala com o Polaris e
    # o segredo interno; os jobs Spark, só o service account do pipeline. Nenhum lê seaweedfs/*.
    trino = ["trino/*", "keycloak/clients/trino", "keycloak/clients/svc-trino"]
    spark = ["keycloak/clients/svc-pipeline"]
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

# --- F3 · Catálogo Polaris (ADR 0004) -------------------------------------------------------

# Conexão do Polaris ao banco polaris do Cluster CNPG (chart oficial: chaves username, password e
# jdbcUrl). A senha é a mesma do role gerenciado pelo CNPG.
resource "vault_kv_secret_v2" "polaris_db" {
  mount = module.openbao_config.kv_mount
  name  = "polaris/db"
  data_json = jsonencode({
    username = "polaris"
    password = random_password.db_role["polaris"].result
    # currentSchema na URL vale para o servidor e para o admin tool (bootstrap). sslmode=require:
    # o CNPG serve TLS por padrão; verify-full (com a CA do CNPG montada) fica para a F9.
    jdbcUrl = "jdbc:postgresql://lakehouse-pg-rw.postgres.svc.cluster.local:5432/polaris?currentSchema=polaris_schema&sslmode=require"
  })
}

resource "random_password" "polaris_root" {
  length  = 40
  special = false
}

# Credencial de bootstrap do realm POLARIS (principal root, autenticação interna): usada só pelo
# admin tool (bootstrap) e pelo job que aplica governance/polaris/*.yaml. Usuários e serviços
# entram pelo Keycloak (SEG-04). credentials_yaml é o formato do --credentials-file do admin tool.
resource "vault_kv_secret_v2" "polaris_root" {
  mount = module.openbao_config.kv_mount
  name  = "polaris/root"
  data_json = jsonencode({
    clientId     = "root"
    clientSecret = random_password.polaris_root.result
    credentials_yaml = yamlencode({
      POLARIS = {
        client-id     = "root"
        client-secret = random_password.polaris_root.result
      }
    })
  })
}

# Chave simétrica que assina os tokens internos do Polaris (só o root os usa). Fixa entre
# reinícios do pod, ao contrário do par RSA aleatório que o chart gera sem secret.
resource "random_password" "polaris_token_key" {
  length  = 64
  special = false
}

resource "vault_kv_secret_v2" "polaris_token_broker" {
  mount = module.openbao_config.kv_mount
  name  = "polaris/token-broker"
  data_json = jsonencode({
    symmetric_key = random_password.polaris_token_key.result
  })
}

# Clients OIDC: os que chamam o Polaris (svc-* com client credentials, SEG-03; pyiceberg com o
# token do usuário, RF-16) e o de login do Trino (RF-08). A stack config os cria no Keycloak.
resource "random_password" "keycloak_client" {
  for_each = toset(["svc-pipeline", "svc-smoke", "svc-trino", "pyiceberg", "trino"])

  length  = 40
  special = false
}

resource "vault_kv_secret_v2" "keycloak_client" {
  for_each = random_password.keycloak_client

  mount = module.openbao_config.kv_mount
  name  = "keycloak/clients/${each.key}"
  data_json = jsonencode({
    clientId     = each.key
    clientSecret = each.value.result
  })
}

# --- F4 · Engines (ADR 0005) ----------------------------------------------------------------

# Segredo da comunicação interna do Trino (coordinator e workers): obrigatório com autenticação
# ligada; também deriva a chave do estado do login OAuth2.
resource "random_password" "trino_internal" {
  length  = 64
  special = false
}

resource "vault_kv_secret_v2" "trino_internal" {
  mount = module.openbao_config.kv_mount
  name  = "trino/internal"
  data_json = jsonencode({
    sharedSecret = random_password.trino_internal.result
  })
}
