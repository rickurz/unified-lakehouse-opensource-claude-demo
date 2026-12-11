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
    error_message = "A stack config de Dev só aplica no contexto kind-lakehouse."
  }
}

variable "openbao_addr" {
  type        = string
  description = "Endereço da API do OpenBao visto do host: port-forward aberto pelo make up (o OpenBao não é publicado no Gateway)."
  default     = "http://127.0.0.1:18200"

  validation {
    condition     = can(regex("^http://(127[.]0[.]0[.]1|localhost):[0-9]+$", var.openbao_addr))
    error_message = "Em Dev o OpenBao só é acessado por port-forward local (http://127.0.0.1:<porta>)."
  }
}

variable "base_domain" {
  type        = string
  description = "Domínio base publicado pelo Gateway (Keycloak e Argo CD em <serviço>.<domínio>)."
  default     = "lakehouse.localtest.me"
}

variable "ca_cert_path" {
  type        = string
  description = "CA de Dev exportada pelo make up (.state/work/lakehouse-dev-ca.crt): valida o TLS do Keycloak e vai para o rootCA do Argo CD."

  validation {
    condition     = endswith(var.ca_cert_path, ".crt")
    error_message = "ca_cert_path deve apontar para o certificado PEM da CA de Dev (.crt)."
  }
}
