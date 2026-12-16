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
      audiences     = ["argocd"]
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

run "client_de_servico_so_client_credentials_e_audiencia" {
  command = plan

  variables {
    groups = ["analyst-vendas", "steward", "data-eng", "platform-admin", "svc-pipeline"]
    clients = {
      pyiceberg = {
        root_url      = "http://localhost:8765"
        redirect_uris = ["http://localhost:8765/callback"]
        secret        = uuid()
        audiences     = ["polaris"]
      }
    }
    service_clients = {
      svc-pipeline = { secret = uuid(), group = "svc-pipeline", audiences = ["polaris"] }
    }
  }

  assert {
    condition = (
      keycloak_openid_client.service["svc-pipeline"].service_accounts_enabled &&
      !keycloak_openid_client.service["svc-pipeline"].standard_flow_enabled &&
      !keycloak_openid_client.service["svc-pipeline"].direct_access_grants_enabled &&
      !keycloak_openid_client.service["svc-pipeline"].full_scope_allowed
    )
    error_message = "Client de serviço: só client credentials, sem login de usuário (SEG-03)."
  }

  assert {
    condition     = keycloak_openid_audience_protocol_mapper.this["svc-pipeline/polaris"].included_custom_audience == "polaris"
    error_message = "O token do pipeline leva aud=polaris."
  }

  assert {
    condition     = keycloak_openid_audience_protocol_mapper.this["pyiceberg/polaris"].add_to_access_token
    error_message = "O token do usuário pelo client pyiceberg leva aud=polaris (RF-16)."
  }

  assert {
    condition     = output.service_clients["svc-pipeline"] == "service-account-svc-pipeline"
    error_message = "O nome do principal no Polaris é o preferred_username do service account."
  }
}

run "client_de_servico_em_grupo_humano_falha" {
  command = plan

  variables {
    service_clients = {
      svc-pipeline = { secret = uuid(), group = "data-eng", audiences = ["polaris"] }
    }
  }

  expect_failures = [var.service_clients]
}

run "client_de_servico_com_grupo_nao_declarado_falha" {
  command = plan

  variables {
    service_clients = {
      svc-pipeline = { secret = uuid(), group = "svc-pipeline", audiences = ["polaris"] }
    }
  }

  expect_failures = [keycloak_openid_client.service]
}

run "client_sem_audiencia_falha" {
  command = plan

  variables {
    service_clients = {
      svc-pipeline = { secret = uuid(), group = "svc-pipeline", audiences = [] }
    }
  }

  expect_failures = [var.service_clients]
}
