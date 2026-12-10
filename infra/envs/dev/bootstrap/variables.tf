variable "state_passphrase" {
  type        = string
  description = "Passphrase da criptografia de state (pbkdf2). Gerada pelo make up; nunca vai para o Git."
  sensitive   = true

  validation {
    condition     = length(var.state_passphrase) >= 16
    error_message = "A passphrase precisa de pelo menos 16 caracteres."
  }
}

variable "kubeconfig_path" {
  type        = string
  description = "Kubeconfig gerado pela stack cluster (output kubeconfig_path)."
}

variable "kube_context" {
  type        = string
  description = "Contexto do kubeconfig. Só o Kind do projeto é aceito."
  default     = "kind-lakehouse"

  validation {
    condition     = var.kube_context == "kind-lakehouse"
    error_message = "A stack bootstrap de Dev só aplica no contexto kind-lakehouse."
  }
}

variable "api_server_host" {
  type        = string
  description = "Host do kube-apiserver na rede do Kind (output api_server_host da stack cluster)."
  default     = "lakehouse-control-plane"
}

variable "registry_host" {
  type        = string
  description = "Registro local no host (output registry_host da stack cluster)."
  default     = "localhost:5001"
}

variable "profile" {
  type        = string
  description = "Perfil de subida (min ou full)."

  validation {
    condition     = contains(["min", "full"], var.profile)
    error_message = "profile deve ser min ou full."
  }
}

variable "git_repo_url" {
  type        = string
  description = "Repositório Git sincronizado pelo Argo CD (HTTPS)."
}

variable "git_revision" {
  type        = string
  description = "Commit sincronizado pelo Argo CD (o HEAD publicado)."
}

variable "base_domain" {
  type        = string
  description = "Domínio base dos serviços (resolve para 127.0.0.1)."
  default     = "lakehouse.localtest.me"
}

variable "node_cidr" {
  description = "Sub-rede IPv4 dos nós do Kind (output node_cidr da stack cluster)."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.node_cidr)) && var.node_cidr != "0.0.0.0/0"
    error_message = "node_cidr precisa ser um CIDR IPv4 específico (nunca 0.0.0.0/0)."
  }
}
