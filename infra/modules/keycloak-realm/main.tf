# Configuração lógica do Keycloak (PRD, camada 3): realm lakehouse, grupos, claim groups, clients
# OIDC e usuários de demonstração. Nenhum usuário local fora do Keycloak (SEG-01, SEG-02).

locals {
  # Usuário fora dos grupos declarados é erro de configuração.
  user_groups = { for u, cfg in nonsensitive(var.users) : u => cfg.group }
}

resource "keycloak_realm" "this" {
  realm        = var.realm
  enabled      = true
  ssl_required = "external"

  registration_allowed     = false
  reset_password_allowed   = false
  remember_me              = false
  login_with_email_allowed = true

  access_token_lifespan = var.access_token_lifespan

  security_defenses {
    brute_force_detection {
      permanent_lockout        = false
      max_login_failures       = 10
      wait_increment_seconds   = 60
      max_failure_wait_seconds = 900
    }
  }
}

# Eventos de login e de administração para a auditoria (SEG-17; coleta no Loki na F5).
resource "keycloak_realm_events" "this" {
  realm_id                     = keycloak_realm.this.id
  events_enabled               = true
  events_expiration            = 604800
  admin_events_enabled         = true
  admin_events_details_enabled = true
  events_listeners             = ["jboss-logging"]
}

resource "keycloak_group" "this" {
  for_each = toset(var.groups)

  realm_id = keycloak_realm.this.id
  name     = each.key
}

# Claim "groups" (nomes simples, sem caminho) no ID token, access token e userinfo.
resource "keycloak_openid_client_scope" "groups" {
  realm_id               = keycloak_realm.this.id
  name                   = "groups"
  description            = "Grupos do usuário (claim groups), usados por Argo CD, Polaris, Trino e Superset."
  include_in_token_scope = true
}

resource "keycloak_openid_group_membership_protocol_mapper" "groups" {
  realm_id        = keycloak_realm.this.id
  client_scope_id = keycloak_openid_client_scope.groups.id
  name            = "groups"
  claim_name      = "groups"
  full_path       = false
}

resource "keycloak_openid_client" "this" {
  for_each = nonsensitive(toset(keys(var.clients)))

  realm_id  = keycloak_realm.this.id
  client_id = each.key
  name      = each.key
  enabled   = true

  access_type                  = "CONFIDENTIAL"
  client_secret                = var.clients[each.key].secret
  standard_flow_enabled        = true
  direct_access_grants_enabled = false
  implicit_flow_enabled        = false
  service_accounts_enabled     = false
  # Só os papéis atribuídos ao client vão no token, não todos os do realm.
  full_scope_allowed = false

  root_url            = var.clients[each.key].root_url
  base_url            = var.clients[each.key].root_url
  valid_redirect_uris = var.clients[each.key].redirect_uris
  web_origins         = [var.clients[each.key].root_url]
}

resource "keycloak_client_scope_assignments" "this" {
  for_each = keycloak_openid_client.this

  realm_id  = keycloak_realm.this.id
  client_id = each.value.id
  # "basic" traz o sub (Keycloak 25+); "groups" é o escopo acima. Sem escopos opcionais
  # (nada de offline_access: refresh tokens de longa duração não são usados).
  default_scopes  = ["basic", "profile", "email", "roles", "web-origins", "acr", keycloak_openid_client_scope.groups.name]
  optional_scopes = []
}

resource "keycloak_user" "this" {
  for_each = local.user_groups

  realm_id       = keycloak_realm.this.id
  username       = each.key
  enabled        = true
  email          = var.users[each.key].email
  email_verified = true
  first_name     = var.users[each.key].firstName
  last_name      = var.users[each.key].lastName

  initial_password {
    value     = var.users[each.key].password
    temporary = false
  }

  lifecycle {
    precondition {
      condition     = contains(var.groups, each.value)
      error_message = "O usuário ${each.key} está no grupo ${each.value}, que não foi declarado em groups."
    }
  }
}

resource "keycloak_user_groups" "this" {
  for_each = local.user_groups

  realm_id  = keycloak_realm.this.id
  user_id   = keycloak_user.this[each.key].id
  group_ids = [keycloak_group.this[each.value].id]
}
