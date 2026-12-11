output "address" {
  description = "Endereço interno da API do OpenBao (HTTP no Kind; TLS em Prod)."
  value       = "http://openbao.${var.namespace}.svc.cluster.local:8200"
}

output "root_token_secret" {
  description = "Secret Kubernetes com o token raiz do modo dev (chave token), lido pela stack secrets e por make credentials."
  value       = { namespace = var.namespace, name = kubernetes_secret_v1.root_token.metadata[0].name, key = "token" }
}

output "release" {
  description = "Nome e versão do release Helm do OpenBao."
  value       = { name = helm_release.openbao.name, version = helm_release.openbao.version }
}
