variable "kv_mount" {
  type        = string
  description = "Mount KV v2 com os segredos da plataforma (o secret/ do modo dev não é usado)."
  default     = "lakehouse"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.kv_mount)) && var.kv_mount != "secret"
    error_message = "kv_mount deve ser um nome simples e diferente de secret (mount padrão do modo dev)."
  }
}

variable "consumers" {
  type        = map(list(string))
  description = <<-EOT
    Namespace -> caminhos (relativos ao kv_mount) que o SecretStore daquele namespace pode ler.
    Cada namespace ganha uma policy só de leitura e um role de Kubernetes auth ligado ao
    ServiceAccount do SecretStore (SEG-03, SEG-11). Ex.: { keycloak = ["keycloak/*", "postgres/roles/keycloak"] }.
  EOT

  validation {
    condition     = length(var.consumers) > 0 && alltrue([for ns in keys(var.consumers) : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", ns))])
    error_message = "consumers precisa de ao menos um namespace com nome válido."
  }

  validation {
    condition     = alltrue(flatten([for paths in values(var.consumers) : [for p in paths : can(regex("^[a-z0-9][-a-z0-9/]*(/[*])?$", p)) && p != "*"]]))
    error_message = "Os caminhos devem ser relativos ao mount e nunca o curinga total (*)."
  }
}

variable "service_account" {
  type        = string
  description = "ServiceAccount que o SecretStore de cada namespace usa no Kubernetes auth."
  default     = "eso-openbao"
}

variable "token_ttl" {
  type        = number
  description = "TTL (segundos) do token emitido pelo Kubernetes auth."
  default     = 3600

  validation {
    condition     = var.token_ttl > 0 && var.token_ttl <= 3600
    error_message = "token_ttl deve ficar entre 1 s e 1 h."
  }
}

variable "audience" {
  type        = string
  description = "Audience exigida no token do ServiceAccount (o SecretStore pede o token com ela)."
  default     = "openbao"
}
