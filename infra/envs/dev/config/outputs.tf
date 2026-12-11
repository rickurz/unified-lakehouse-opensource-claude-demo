output "issuer" {
  description = "Emissor OIDC do realm lakehouse."
  value       = local.issuer
}

output "clients" {
  description = "Clients OIDC criados no realm."
  value       = module.realm.clients
}

output "groups" {
  description = "Grupos do realm (SEG-01)."
  value       = sort(keys(module.realm.groups))
}
