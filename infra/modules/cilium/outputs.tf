output "release" {
  description = "Nome e versão do release Helm do Cilium."
  value       = { name = helm_release.cilium.name, version = helm_release.cilium.version }
}
