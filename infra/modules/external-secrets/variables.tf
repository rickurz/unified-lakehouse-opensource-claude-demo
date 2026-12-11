variable "chart" {
  type = object({
    repo    = string
    name    = string
    version = string
  })
  description = "Chart do External Secrets Operator, como em versions.lock.yaml (components.external-secrets.chart)."
}

variable "images" {
  type = list(object({
    repo   = string
    tag    = string
    digest = string
  }))
  description = "Imagem do External Secrets Operator (ghcr.io/external-secrets/external-secrets) com digest."

  validation {
    condition     = length([for i in var.images : i if endswith(i.repo, "/external-secrets")]) == 1
    error_message = "images precisa de exatamente uma imagem .../external-secrets."
  }

  validation {
    condition     = alltrue([for i in var.images : can(regex("^sha256:[a-f0-9]{64}$", i.digest))])
    error_message = "Toda imagem precisa de digest sha256."
  }
}

variable "namespace" {
  type        = string
  description = "Namespace já criado pelo k8s-base (PSS restricted, default-deny e saída para o apiserver)."
  default     = "external-secrets"
}

variable "openbao" {
  type = object({
    namespace = string
    port      = number
  })
  description = "Onde fica a API do OpenBao: o controlador só tem saída para ela (e para o apiserver)."
  default     = { namespace = "openbao", port = 8200 }
}
