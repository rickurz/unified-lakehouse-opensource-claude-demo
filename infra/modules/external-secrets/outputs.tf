output "release" {
  description = "Nome e versão do release Helm do External Secrets Operator."
  value       = { name = helm_release.external_secrets.name, version = helm_release.external_secrets.version }
}
