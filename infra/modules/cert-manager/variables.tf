variable "chart" {
  type = object({
    repo    = string
    name    = string
    version = string
  })
  description = "Chart do cert-manager, como em versions.lock.yaml (components.cert-manager.chart)."
}

variable "images" {
  type = list(object({
    repo   = string
    tag    = string
    digest = string
  }))
  description = "Imagens do cert-manager (controller, webhook, cainjector, startupapicheck) com digest."

  validation {
    condition = alltrue([
      for c in ["controller", "webhook", "cainjector", "startupapicheck"] :
      length([for i in var.images : i if endswith(i.repo, "/cert-manager-${c}")]) == 1
    ])
    error_message = "images precisa de uma imagem para cada componente: controller, webhook, cainjector e startupapicheck."
  }

  validation {
    condition     = alltrue([for i in var.images : can(regex("^sha256:[a-f0-9]{64}$", i.digest))])
    error_message = "Toda imagem precisa de digest sha256."
  }
}

variable "namespace" {
  type        = string
  description = "Namespace já criado pelo k8s-base (PSS restricted, default-deny e saída para o apiserver)."
  default     = "cert-manager"
}
