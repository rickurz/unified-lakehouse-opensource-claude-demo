variable "name" {
  type        = string
  description = "Nome do cluster Kind. O contexto do kubeconfig fica kind-<name>."
  default     = "lakehouse"

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.name))
    error_message = "O nome deve ser um rótulo DNS em minúsculas (ex.: lakehouse)."
  }
}

variable "workers" {
  type        = number
  description = "Quantidade de nós worker: 2 no perfil min, 3 no perfil full."

  validation {
    condition     = var.workers >= 1 && var.workers <= 5 && floor(var.workers) == var.workers
    error_message = "workers deve ser um inteiro entre 1 e 5."
  }
}

variable "node_image" {
  type        = string
  description = "Imagem kindest/node fixada com digest (repo:tag@sha256:...), vinda do versions.lock.yaml."

  validation {
    condition     = can(regex("^[^ ]+:[^ ]+@sha256:[a-f0-9]{64}$", var.node_image))
    error_message = "node_image precisa de tag e digest (repo:tag@sha256:...)."
  }
}

variable "registry_image" {
  type        = string
  description = "Imagem do registro local (CNCF Distribution) fixada com digest."

  validation {
    condition     = can(regex("^[^ ]+:[^ ]+@sha256:[a-f0-9]{64}$", var.registry_image))
    error_message = "registry_image precisa de tag e digest (repo:tag@sha256:...)."
  }
}

variable "registry_port" {
  type        = number
  description = "Porta do host (em 127.0.0.1) onde o registro local fica exposto."
  default     = 5001

  validation {
    condition     = var.registry_port > 1024 && var.registry_port < 65536
    error_message = "registry_port deve estar entre 1025 e 65535."
  }
}

variable "http_host_port" {
  type        = number
  description = "Porta HTTP do host mapeada para o Envoy Gateway (NodePort 30080)."
  default     = 80

  validation {
    condition     = var.http_host_port > 0 && var.http_host_port < 65536
    error_message = "http_host_port deve ser uma porta TCP válida."
  }
}

variable "https_host_port" {
  type        = number
  description = "Porta HTTPS do host mapeada para o Envoy Gateway (NodePort 30443)."
  default     = 443

  validation {
    condition     = var.https_host_port > 0 && var.https_host_port < 65536
    error_message = "https_host_port deve ser uma porta TCP válida."
  }
}

variable "work_dir" {
  type        = string
  description = "Diretório local (fora do Git) para o kubeconfig e a configuração do containerd montada nos nós."
}
