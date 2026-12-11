variable "namespaces" {
  description = <<-EOT
    Namespaces da plataforma criados pelo OpenTofu, por nome.
    - pod_security: nível do Pod Security Admission (enforce, audit e warn). Exceção a "restricted" exige ADR.
    - allow_apiserver_egress: libera saída TCP 6443 (kube-apiserver), para operadores e controladores.
    - webhook_ports: portas de webhooks de admissão/conversão chamados pelo kube-apiserver.
    Todo namespace recebe NetworkPolicy default-deny (ingress e egress), mais DNS e tráfego interno.
  EOT
  type = map(object({
    pod_security           = optional(string, "restricted")
    allow_apiserver_egress = optional(bool, false)
    webhook_ports          = optional(list(number), [])
  }))

  validation {
    condition     = alltrue([for ns in values(var.namespaces) : contains(["restricted", "baseline", "privileged"], ns.pod_security)])
    error_message = "pod_security deve ser restricted, baseline ou privileged."
  }

  validation {
    condition     = alltrue([for name in keys(var.namespaces) : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", name)) && length(name) <= 63])
    error_message = "Os nomes de namespace devem ser rótulos DNS válidos."
  }

  validation {
    condition     = alltrue(flatten([for ns in values(var.namespaces) : [for p in ns.webhook_ports : p >= 1024 && p <= 65535]]))
    error_message = "webhook_ports aceita só portas não privilegiadas (1024-65535)."
  }

  validation {
    condition     = length(setintersection(keys(var.namespaces), ["default", "kube-system", "kube-public", "kube-node-lease"])) == 0
    error_message = "Namespaces do sistema não são gerenciados por este módulo."
  }
}

variable "registry_host" {
  type        = string
  description = "Endereço do registro local no host (ex.: localhost:5001), publicado no ConfigMap local-registry-hosting (KEP-1755)."
  default     = null
}

variable "apiserver_cidrs" {
  description = "Sub-redes dos nós (onde roda o kube-apiserver) liberadas na porta 6443 para os namespaces com allow_apiserver_egress."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.apiserver_cidrs : can(cidrnetmask(c)) && c != "0.0.0.0/0"])
    error_message = "apiserver_cidrs aceita só CIDRs IPv4 específicos (nunca 0.0.0.0/0)."
  }
}

variable "gateway_dns" {
  description = <<-EOT
    Reescreve no CoreDNS os nomes *.<domain> para o Service do Gateway, para que pods (ex.: Argo CD
    validando o emissor OIDC do Keycloak) usem a mesma URL pública dos navegadores: em Dev o domínio
    resolve para 127.0.0.1 fora do cluster. null desliga (Prod usa DNS real).
  EOT
  type = object({
    domain  = string
    service = string
  })
  default = null

  validation {
    condition = var.gateway_dns == null || (
      can(regex("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$", var.gateway_dns.domain)) &&
      can(regex("^[a-z0-9-]+[.][a-z0-9-]+[.]svc[.]cluster[.]local$", var.gateway_dns.service))
    )
    error_message = "gateway_dns.domain deve ser um domínio DNS e gateway_dns.service um FQDN <svc>.<ns>.svc.cluster.local."
  }
}
