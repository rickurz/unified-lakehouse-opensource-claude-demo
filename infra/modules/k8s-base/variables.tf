variable "namespaces" {
  description = <<-EOT
    Namespaces da plataforma criados pelo OpenTofu, por nome.
    - pod_security: nível do Pod Security Admission (enforce, audit e warn). Exceção a "restricted" exige ADR.
    - allow_apiserver_egress: libera saída TCP 6443 (kube-apiserver), para operadores e controladores.
    Todo namespace recebe NetworkPolicy default-deny (ingress e egress), mais DNS e tráfego interno.
  EOT
  type = map(object({
    pod_security           = optional(string, "restricted")
    allow_apiserver_egress = optional(bool, false)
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
    condition     = length(setintersection(keys(var.namespaces), ["default", "kube-system", "kube-public", "kube-node-lease"])) == 0
    error_message = "Namespaces do sistema não são gerenciados por este módulo."
  }
}

variable "registry_host" {
  type        = string
  description = "Endereço do registro local no host (ex.: localhost:5001), publicado no ConfigMap local-registry-hosting (KEP-1755)."
  default     = null
}
