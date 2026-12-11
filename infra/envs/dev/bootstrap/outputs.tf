output "argocd_url" {
  description = "URL do Argo CD."
  value       = module.argocd.url
}

output "root_app" {
  description = "Application raiz do app-of-apps."
  value       = module.argocd.root_app
}

output "openbao" {
  description = "Endereço interno do OpenBao e o Secret com o token raiz do modo dev (usados pela stack secrets e por make credentials)."
  value       = { address = module.openbao.address, root_token_secret = module.openbao.root_token_secret }
}
