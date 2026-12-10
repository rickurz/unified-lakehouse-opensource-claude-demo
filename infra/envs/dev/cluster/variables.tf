variable "state_passphrase" {
  type        = string
  description = "Passphrase da criptografia de state (pbkdf2). Gerada pelo make up; nunca vai para o Git."
  sensitive   = true

  validation {
    condition     = length(var.state_passphrase) >= 16
    error_message = "A passphrase precisa de pelo menos 16 caracteres."
  }
}

variable "profile" {
  type        = string
  description = "Perfil de subida (min ou full): define a quantidade de workers."

  validation {
    condition     = contains(["min", "full"], var.profile)
    error_message = "profile deve ser min ou full."
  }
}

variable "cluster_name" {
  type        = string
  description = "Nome do cluster Kind (o contexto fica kind-<nome>)."
  default     = "lakehouse"
}

variable "http_host_port" {
  type        = number
  description = "Porta HTTP do host para o Envoy Gateway."
  default     = 80
}

variable "https_host_port" {
  type        = number
  description = "Porta HTTPS do host para o Envoy Gateway."
  default     = 443
}
