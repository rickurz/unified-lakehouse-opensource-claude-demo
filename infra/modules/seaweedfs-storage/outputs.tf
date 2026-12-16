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
  description = "Caminho no OpenBao (KV v2) da chave estática do Polaris (chamador do STS). Em Prod não existe: o Polaris usa Pod Identity."
  value       = "${var.kv_mount}/${vault_kv_secret_v2.identity.name}"
}

output "sts_endpoint" {
  description = "Endpoint do STS (o mesmo gateway S3 do SeaweedFS). Em Prod, o STS regional da AWS."
  value       = "http://${var.service}.${var.namespace}.svc.cluster.local:8333"
}

output "sts_role_arn" {
  description = "ARN da role do catálogo assumida pelo Polaris (roleArn do storageConfigInfo)."
  value       = local.role_arn
}

output "session_duration" {
  description = "TTL (segundos) das credenciais temporárias."
  value       = var.session_duration
}
