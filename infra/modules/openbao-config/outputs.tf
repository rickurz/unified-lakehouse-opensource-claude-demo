output "kv_mount" {
  description = "Mount KV v2 (usado como path do SecretStore, version v2)."
  value       = vault_mount.kv.path
}

output "auth_path" {
  description = "Mount do Kubernetes auth (mountPath do SecretStore)."
  value       = vault_auth_backend.kubernetes.path
}

output "roles" {
  description = "Namespace -> role do Kubernetes auth."
  value       = { for ns, r in vault_kubernetes_auth_backend_role.consumer : ns => r.role_name }
}
