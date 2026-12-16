# Camada 3b (Dev): configuração lógica do Keycloak (realm, grupos, clients, usuários de demonstração)
# e o SSO do Argo CD. Roda depois que o Keycloak (app do Argo CD) fica Healthy; as senhas vêm do
# OpenBao, escritas pela stack secrets (ADR 0003).

terraform {
  required_version = "~> 1.12"

  required_providers {
    keycloak = {
      source  = "keycloak/keycloak"
      version = "~> 5.11"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.14"
    }
  }

  backend "local" {
    path = "../.state/config.tfstate"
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
  kv_mount   = "lakehouse"
  demo_users = yamldecode(file("${path.root}/../demo-users.yaml")).users
  keycloak   = "https://keycloak.${var.base_domain}"
  argocd     = "https://argocd.${var.base_domain}"
  trino      = "https://trino.${var.base_domain}"
  issuer     = "${local.keycloak}/realms/${module.realm.realm}"
}

# Credencial do admin só na configuração do provider: efêmera, não vai para o state.
ephemeral "vault_kv_secret_v2" "keycloak_admin" {
  mount = local.kv_mount
  name  = "keycloak/admin"
}

# Os valores abaixo viram atributos de recursos do Keycloak (senha inicial, client secret) e ficam
# no state criptografado de qualquer forma; o recurso efêmero não serve para isso.
data "vault_kv_secret_v2" "argocd_client" {
  mount = local.kv_mount
  name  = "argocd/oidc"
}

data "vault_kv_secret_v2" "demo_user" {
  for_each = local.demo_users

  mount = local.kv_mount
  name  = "demo/users/${each.key}"
}

# Admin de bootstrap do realm master, pela URL pública (mesma CA de Dev dos navegadores).
provider "keycloak" {
  client_id           = "admin-cli"
  username            = ephemeral.vault_kv_secret_v2.keycloak_admin.data["username"]
  password            = ephemeral.vault_kv_secret_v2.keycloak_admin.data["password"]
  url                 = local.keycloak
  root_ca_certificate = file(var.ca_cert_path)
}

data "vault_kv_secret_v2" "keycloak_client" {
  for_each = toset(["svc-pipeline", "svc-smoke", "svc-trino", "pyiceberg", "trino"])

  mount = local.kv_mount
  name  = "keycloak/clients/${each.key}"
}

module "realm" {
  source = "../../../modules/keycloak-realm"

  # svc-pipeline: grupo do service account do pipeline (principal role no Polaris, SEG-05).
  # svc-smoke: service account dos testes de integração (escreve em raw, bronze e silver; não em gold).
  # svc-trino: service account com que o Trino lê o catálogo (só leitura, ADR 0005).
  groups = ["analyst-vendas", "steward", "data-eng", "platform-admin", "svc-pipeline", "svc-smoke", "svc-trino"]
  users = {
    for u, cfg in local.demo_users : u => merge(cfg, {
      password = data.vault_kv_secret_v2.demo_user[u].data["password"]
    })
  }
  clients = {
    argocd = {
      root_url      = local.argocd
      redirect_uris = ["${local.argocd}/auth/callback"]
      secret        = data.vault_kv_secret_v2.argocd_client.data["clientSecret"]
      # O Trino aceita access token sem aud: todo client do realm declara a sua audiência, para
      # que um token emitido para outro serviço não sirva no Trino (ADR 0005).
      audiences = ["argocd"]
    }
    # Login de usuários no Trino (RF-08, SEG-02): UI, CLI e JDBC passam pelo mesmo callback.
    trino = {
      root_url      = local.trino
      redirect_uris = ["${local.trino}/oauth2/callback", "${local.trino}/ui/logout/logout.html"]
      secret        = data.vault_kv_secret_v2.keycloak_client["trino"].data["clientSecret"]
      audiences     = ["trino"]
    }
    # PyIceberg/notebooks com o token do próprio usuário (RF-16); aud=polaris para o catálogo.
    # Redirect só para localhost (callback local do cliente Python).
    pyiceberg = {
      root_url      = "http://localhost:8765"
      redirect_uris = ["http://localhost:8765/callback"]
      secret        = data.vault_kv_secret_v2.keycloak_client["pyiceberg"].data["clientSecret"]
      audiences     = ["polaris"]
      pkce          = true
    }
  }
  # Pipeline (Spark na F4, Airflow na F6): client credentials, principal role svc-pipeline.
  service_clients = {
    svc-pipeline = {
      secret    = data.vault_kv_secret_v2.keycloak_client["svc-pipeline"].data["clientSecret"]
      group     = "svc-pipeline"
      audiences = ["polaris"]
    }
    # Testes de integração (make smoke): principal role svc-smoke, sem escrita em gold.
    svc-smoke = {
      secret    = data.vault_kv_secret_v2.keycloak_client["svc-smoke"].data["clientSecret"]
      group     = "svc-smoke"
      audiences = ["polaris"]
    }
    # Trino -> Polaris: principal role svc-trino, só leitura em bronze, silver e gold.
    svc-trino = {
      secret    = data.vault_kv_secret_v2.keycloak_client["svc-trino"].data["clientSecret"]
      group     = "svc-trino"
      audiences = ["polaris"]
    }
  }
}

# SSO do Argo CD (SEG-02). O clientSecret fica no Secret argocd-oidc-keycloak (ExternalSecret do
# platform-secrets); aqui vai só a referência. A RBAC por grupo está na stack bootstrap.
resource "kubernetes_config_map_v1_data" "argocd_oidc" {
  metadata {
    name      = "argocd-cm"
    namespace = "argocd"
  }

  data = {
    "oidc.config" = yamlencode({
      name            = "Keycloak"
      issuer          = local.issuer
      clientID        = "argocd"
      clientSecret    = "$argocd-oidc-keycloak:clientSecret"
      requestedScopes = ["openid", "profile", "email", "groups"]
      rootCA          = file(var.ca_cert_path)
    })
  }

  force         = true
  field_manager = "opentofu-config"

  depends_on = [module.realm]
}

# CA de Dev no trust store do argocd-server (SSL_CERT_DIR, módulo argocd): a validação da
# sessão OIDC no Argo CD 3.6 não usa o rootCA do oidc.config. Não é segredo (certificado público).
resource "kubernetes_config_map_v1" "argocd_extra_ca" {
  metadata {
    name      = "lakehouse-dev-ca"
    namespace = "argocd"
    labels    = { "app.kubernetes.io/part-of" = "argocd" }
  }

  data = {
    "lakehouse-dev-ca.crt" = file(var.ca_cert_path)
  }
}

# O Go carrega o trust store uma vez por processo: a anotação com o hash da CA reinicia o
# argocd-server quando a CA muda (e na primeira vez, quando o ConfigMap passa a existir).
resource "kubernetes_annotations" "argocd_server_ca" {
  api_version = "apps/v1"
  kind        = "Deployment"

  metadata {
    name      = "argocd-server"
    namespace = "argocd"
  }

  template_annotations = {
    "lakehouse.dev/extra-ca-sha256" = sha256(file(var.ca_cert_path))
  }

  force         = true
  field_manager = "opentofu-config"

  depends_on = [kubernetes_config_map_v1.argocd_extra_ca, kubernetes_config_map_v1_data.argocd_oidc]
}
