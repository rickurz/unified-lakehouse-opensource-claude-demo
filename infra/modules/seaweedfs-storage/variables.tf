variable "bucket" {
  type        = string
  description = "Bucket do lakehouse (criado com versionamento pelo chart do SeaweedFS, app seaweedfs)."
  default     = "lakehouse-dev"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket))
    error_message = "bucket deve seguir as regras de nome de bucket S3."
  }
}

variable "region" {
  type        = string
  description = "Região informada aos clientes S3 (o SeaweedFS aceita qualquer uma; mantém a interface do S3 de Prod)."
  default     = "us-east-1"
}

variable "namespace" {
  type        = string
  description = "Namespace do SeaweedFS."
  default     = "seaweedfs"
}

variable "service" {
  type        = string
  description = "Service do gateway S3 (modo allInOne do chart oficial)."
  default     = "seaweedfs-all-in-one"
}

variable "kv_mount" {
  type        = string
  description = "Mount KV v2 do OpenBao onde ficam as credenciais."
}

variable "identity" {
  type        = string
  description = "Única identidade S3 com chave estática: o Polaris, que a usa para chamar o STS (cenário 6). Engines nunca recebem estas chaves."
  default     = "polaris"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.identity))
    error_message = "identity deve ser um nome curto em minúsculas."
  }
}

variable "catalog_role" {
  type        = string
  description = "Role do STS assumida pelo Polaris para o catálogo (credential vending, ADR 0004). Mesmo nome da role IAM de Prod (polaris-catalog-<catalogo>)."
  default     = "polaris-catalog-lakehouse"

  validation {
    condition     = can(regex("^polaris-catalog-[a-z0-9-]+$", var.catalog_role))
    error_message = "catalog_role segue o padrão polaris-catalog-<catalogo> (PRD, IAM de Prod)."
  }
}

variable "catalog_prefix" {
  type        = string
  description = "Prefixo do catálogo no bucket (allowedLocations do Polaris). A role só alcança este prefixo."
  default     = "lakehouse"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]*(/[a-z0-9][a-z0-9_-]*)*/?$", var.catalog_prefix))
    error_message = "catalog_prefix deve ser um caminho relativo não vazio (sem / no início)."
  }
}

variable "session_duration" {
  type        = number
  description = "Duração máxima (segundos) das credenciais temporárias entregues pelo STS. TTL ≤ 1 h (PRD)."
  default     = 3600

  validation {
    condition     = var.session_duration >= 900 && var.session_duration <= 3600
    error_message = "session_duration deve ficar entre 900 e 3600 segundos (TTL ≤ 1 h)."
  }
}
