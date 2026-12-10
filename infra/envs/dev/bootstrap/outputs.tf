output "argocd_url" {
  description = "URL do Argo CD."
  value       = module.argocd.url
}

output "root_app" {
  description = "Application raiz do app-of-apps."
  value       = module.argocd.root_app
}
