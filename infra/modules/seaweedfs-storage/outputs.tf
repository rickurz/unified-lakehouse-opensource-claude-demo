# Mesma interface do módulo S3 de Prod: endpoint, region, bucket.
output "endpoint" {
  description = "Endpoint S3 interno (path-style)."
  value       = "http://${var.service}.${var.namespace}.svc.cluster.local:8333"
}

output "region" {
  description = "Região S3 informada aos clientes."
  value       = var.region
}

output "bucket" {
  description = "Bucket do lakehouse."
  value       = var.bucket
}

output "credentials_path" {
  description = "Caminho no OpenBao (KV v2) da chave estática do Polaris. Em Prod não existe: o Polaris usa STS."
  value       = "${var.kv_mount}/${vault_kv_secret_v2.identity.name}"
}
