mock_provider "keycloak" {}

variables {
  groups = ["analyst-vendas", "steward", "data-eng", "platform-admin"]
  users = {
    "ana.admin"      = { firstName = "Ana", lastName = "Admin", email = "ana@example.test", group = "platform-admin", password = uuid() }
    "alice.analista" = { firstName = "Alice", lastName = "Analista", email = "alice@example.test", group = "analyst-vendas", password = uuid() }
  }
  clients = {
    argocd = {
      root_url      = "https://argocd.lakehouse.localtest.me"
      redirect_uris = ["https://argocd.lakehouse.localtest.me/auth/callback"]
      secret        = uuid()
    }
  }
}

run "realm_grupos_e_usuarios" {
  command = plan

  assert {
    condition     = keycloak_realm.this.realm == "lakehouse" && keycloak_realm.this.registration_allowed == false
    error_message = "Realm lakehouse sem autocadastro (SEG-01)."
  }

  assert {
    condition     = length(keycloak_group.this) == 4
    error_message = "Os quatro grupos do PRD devem existir."
  }

  assert {
    condition     = keycloak_user.this["ana.admin"].initial_password[0].temporary == false
    error_message = "A senha gerada é a definitiva (make credentials mostra a mesma)."
  }
}

run "client_confidencial_so_com_authorization_code" {
  command = plan

  assert {
    condition = (
      keycloak_openid_client.this["argocd"].access_type == "CONFIDENTIAL" &&
      keycloak_openid_client.this["argocd"].direct_access_grants_enabled == false &&
      keycloak_openid_client.this["argocd"].implicit_flow_enabled == false &&
      keycloak_openid_client.this["argocd"].full_scope_allowed == false
    )
    error_message = "Clients de usuário: confidenciais, sem password grant nem implicit."
  }

  assert {
    condition     = contains(keycloak_client_scope_assignments.this["argocd"].default_scopes, "groups")
    error_message = "O client precisa do escopo groups para a RBAC do Argo CD."
  }
}

run "claim_groups_sem_caminho" {
  command = plan

  assert {
    condition     = keycloak_openid_group_membership_protocol_mapper.groups.full_path == false && keycloak_openid_group_membership_protocol_mapper.groups.claim_name == "groups"
    error_message = "A claim groups traz o nome simples do grupo (ex.: platform-admin)."
  }
}

run "auditoria_de_eventos_ligada" {
  command = plan

  assert {
    condition     = keycloak_realm_events.this.admin_events_enabled && keycloak_realm_events.this.events_enabled
    error_message = "Eventos de login e de admin alimentam a auditoria (SEG-17)."
  }
}

run "rejeita_grupo_fora_do_padrao" {
  command = plan

  variables {
    groups = ["admins"]
  }

  expect_failures = [var.groups]
}

run "usuario_em_grupo_nao_declarado_falha" {
  command = plan

  variables {
    groups = ["data-eng"]
  }

  expect_failures = [keycloak_user.this]
}
