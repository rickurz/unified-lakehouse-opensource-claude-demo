output "realm" {
  description = "Nome do realm."
  value       = keycloak_realm.this.realm
}

output "groups" {
  description = "Grupos criados (nome -> id)."
  value       = { for name, g in keycloak_group.this : name => g.id }
}

output "clients" {
  description = "client_id dos clients OIDC criados."
  value       = sort([for c in keycloak_openid_client.this : c.client_id])
}

output "service_clients" {
  description = "client_id -> nome do service account (preferred_username), usado como nome do principal no Polaris."
  value       = { for id, c in keycloak_openid_client.service : id => "service-account-${id}" }
}
