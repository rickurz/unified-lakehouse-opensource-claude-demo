output "release" {
  description = "Nome e versão do release Helm do cert-manager."
  value       = { name = helm_release.cert_manager.name, version = helm_release.cert_manager.version }
}
