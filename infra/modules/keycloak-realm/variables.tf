variable "realm" {
  type        = string
  description = "Realm da plataforma (SEG-01)."
  default     = "lakehouse"
}

variable "groups" {
  type        = list(string)
  description = "Grupos por domínio e papel (SEG-01): data-eng, analyst-<dominio>, steward, platform-admin."

  validation {
    condition     = alltrue([for g in var.groups : can(regex("^(data-eng|steward|platform-admin|analyst-[a-z0-9-]+)$", g))])
    error_message = "Grupos aceitos: data-eng, steward, platform-admin ou analyst-<dominio> (SEG-01)."
  }
}

variable "users" {
  type = map(object({
    firstName = string
    lastName  = string
    email     = string
    group     = string
    password  = string
  }))
  description = "Usuários de demonstração (senhas geradas pela stack secrets e lidas do OpenBao)."
  sensitive   = true
}

variable "clients" {
  type = map(object({
    root_url      = string
    redirect_uris = list(string)
    secret        = string
  }))
  description = "Clients OIDC confidenciais (authorization code), por client_id. Ex.: argocd."
  sensitive   = true
}

variable "access_token_lifespan" {
  type        = string
  description = "Vida do access token (formato Go, ex.: 5m). Tokens curtos limitam o reuso."
  default     = "5m"
}
