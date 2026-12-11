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
  description = "Única identidade S3 com chave estática: o Polaris (stsUnavailable, cenário 6). Engines nunca recebem estas chaves."
  default     = "polaris"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.identity))
    error_message = "identity deve ser um nome curto em minúsculas."
  }
}
