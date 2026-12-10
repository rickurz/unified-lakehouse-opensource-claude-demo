output "url" {
  description = "URL pública do Argo CD."
  value       = "https://${var.domain}"
}

output "root_app" {
  description = "Nome da Application raiz (app-of-apps)."
  value       = "lakehouse-root"
}
