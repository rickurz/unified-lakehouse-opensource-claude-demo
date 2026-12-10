variable "chart" {
  type = object({
    repo    = string
    name    = string
    version = string
  })
  description = "Chart do Cilium, como em versions.lock.yaml (components.cilium.chart)."
}

variable "images" {
  type = list(object({
    repo   = string
    tag    = string
    digest = string
  }))
  description = "Imagens do Cilium (agente e operator-generic) com digest, como em versions.lock.yaml."

  validation {
    condition     = length([for i in var.images : i if endswith(i.repo, "/cilium")]) == 1 && length([for i in var.images : i if endswith(i.repo, "/operator-generic")]) == 1
    error_message = "images precisa conter a imagem do agente (…/cilium) e do operador (…/operator-generic)."
  }

  validation {
    condition     = alltrue([for i in var.images : can(regex("^sha256:[a-f0-9]{64}$", i.digest))])
    error_message = "Toda imagem precisa de digest sha256."
  }
}

variable "api_server_host" {
  type        = string
  description = "Host do kube-apiserver visível pelos nós (sem kube-proxy, o Cilium fala direto com ele)."
}

variable "api_server_port" {
  type        = number
  description = "Porta do kube-apiserver."
  default     = 6443
}

variable "operator_replicas" {
  type        = number
  description = "Réplicas do cilium-operator (1 em Dev)."
  default     = 1

  validation {
    condition     = var.operator_replicas >= 1
    error_message = "operator_replicas deve ser pelo menos 1."
  }
}
