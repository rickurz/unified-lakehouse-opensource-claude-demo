variable "realm" {
  type        = string
  description = "Realm da plataforma (SEG-01)."
  default     = "lakehouse"
}

variable "groups" {
  type        = list(string)
  description = "Grupos por domínio e papel (SEG-01): data-eng, analyst-<dominio>, steward, platform-admin; e svc-<nome> para service accounts."

  validation {
    condition     = alltrue([for g in var.groups : can(regex("^(data-eng|steward|platform-admin|analyst-[a-z0-9-]+|svc-[a-z0-9-]+)$", g))])
    error_message = "Grupos aceitos: data-eng, steward, platform-admin, analyst-<dominio> (SEG-01) ou svc-<nome> (service accounts)."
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
    audiences     = optional(list(string), [])
    pkce          = optional(bool, false)
  }))
  description = <<-EOT
    Clients OIDC confidenciais (authorization code), por client_id. Ex.: argocd.
    audiences: audiências extras no access token (ex.: polaris, para chamar o catálogo com o token do usuário).
    pkce: exige PKCE (S256) no authorization code.
  EOT
  sensitive   = true
}

variable "service_clients" {
  type = map(object({
    secret    = string
    group     = string
    audiences = optional(list(string), [])
  }))
  description = <<-EOT
    Clients de serviço (client credentials, SEG-03), por client_id. Ex.: svc-pipeline.
    O service account do client entra em `group` (claim groups, mapeada para principal role no
    Polaris) e o token leva só as audiências listadas.
  EOT
  sensitive   = true
  default     = {}

  validation {
    condition = nonsensitive(alltrue([
      for id, c in var.service_clients :
      can(regex("^svc-[a-z0-9-]+$", id)) && can(regex("^svc-[a-z0-9-]+$", c.group))
    ]))
    error_message = "Clients de serviço e seus grupos seguem o padrão svc-<nome>: nunca entram num grupo humano."
  }
}

variable "access_token_lifespan" {
  type        = string
  description = "Vida do access token (formato Go, ex.: 5m). Tokens curtos limitam o reuso."
  default     = "5m"
}
