output "storage" {
  description = "Interface de storage (igual à do S3 de Prod): endpoint, region e bucket."
  value = {
    endpoint = module.storage.endpoint
    region   = module.storage.region
    bucket   = module.storage.bucket
  }
}

output "kv_mount" {
  description = "Mount KV v2 do OpenBao com os segredos da plataforma."
  value       = module.openbao_config.kv_mount
}

output "secret_store_roles" {
  description = "Namespace -> role do Kubernetes auth usado pelo SecretStore daquele namespace."
  value       = module.openbao_config.roles
}
