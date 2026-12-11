mock_provider "vault" {}

variables {
  consumers = {
    keycloak = ["keycloak/*", "postgres/roles/keycloak"]
    postgres = ["postgres/*"]
  }
}

run "policy_so_de_leitura_nos_caminhos_do_namespace" {
  command = plan

  assert {
    condition     = strcontains(vault_policy.consumer["keycloak"].policy, "path \"lakehouse/data/postgres/roles/keycloak\"")
    error_message = "O Keycloak lê só a própria senha de banco, não as dos outros serviços."
  }

  assert {
    condition = alltrue([
      for p in vault_policy.consumer : !strcontains(p.policy, "\"create\"") && !strcontains(p.policy, "\"update\"") && !strcontains(p.policy, "\"list\"")
    ])
    error_message = "As policies dos consumidores são só de leitura."
  }
}

run "role_ligado_ao_service_account_do_namespace" {
  command = plan

  assert {
    condition = (
      vault_kubernetes_auth_backend_role.consumer["postgres"].bound_service_account_namespaces == toset(["postgres"]) &&
      vault_kubernetes_auth_backend_role.consumer["postgres"].bound_service_account_names == toset(["eso-openbao"]) &&
      vault_kubernetes_auth_backend_role.consumer["postgres"].token_max_ttl <= 3600
    )
    error_message = "Cada role aceita só o ServiceAccount do próprio namespace, com token de até 1 h."
  }
}

run "kv_v2_fora_do_mount_padrao" {
  command = plan

  assert {
    condition     = vault_mount.kv.path == "lakehouse" && vault_mount.kv.options["version"] == "2"
    error_message = "Os segredos ficam num KV v2 próprio."
  }
}

run "rejeita_curinga_total" {
  command = plan

  variables {
    consumers = { demo = ["*"] }
  }

  expect_failures = [var.consumers]
}

run "role_exige_audience_do_openbao" {
  command = plan

  assert {
    condition     = vault_kubernetes_auth_backend_role.consumer["keycloak"].audience == "openbao"
    error_message = "O role só aceita tokens emitidos com a audience do OpenBao (SEG-03)."
  }
}
