variable "chart" {
  type = object({
    repo    = string
    name    = string
    version = string
  })
  description = "Chart do OpenBao, como em versions.lock.yaml (components.openbao.chart)."
}

variable "images" {
  type = list(object({
    repo   = string
    tag    = string
    digest = string
  }))
  description = "Imagem do servidor OpenBao (quay.io/openbao/openbao) com digest."

  validation {
    condition     = length([for i in var.images : i if endswith(i.repo, "/openbao")]) == 1
    error_message = "images precisa de exatamente uma imagem .../openbao."
  }

  validation {
    condition     = alltrue([for i in var.images : can(regex("^sha256:[a-f0-9]{64}$", i.digest))])
    error_message = "Toda imagem precisa de digest sha256."
  }
}

variable "namespace" {
  type        = string
  description = "Namespace já criado pelo k8s-base (PSS restricted, default-deny e saída para o apiserver, usada pelo Kubernetes auth)."
  default     = "openbao"
}

variable "mode" {
  type        = string
  description = "dev: armazenamento em memória e sem unseal, só para Kind (PRD, Dev x Prod; ADR 0003). Prod usa HA com Raft e auto-unseal no KMS, fora desta stack."
  default     = "dev"

  validation {
    condition     = var.mode == "dev"
    error_message = "Este módulo só implementa o modo dev (Kind); o OpenBao de Prod é referência (F9)."
  }
}

variable "client_namespaces" {
  type        = list(string)
  description = "Namespaces cujos pods podem chamar a API do OpenBao (porta 8200), ex.: external-secrets."
  default     = ["external-secrets"]

  validation {
    condition     = length(var.client_namespaces) > 0 && alltrue([for n in var.client_namespaces : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", n))])
    error_message = "client_namespaces precisa de ao menos um nome de namespace válido."
  }
}
