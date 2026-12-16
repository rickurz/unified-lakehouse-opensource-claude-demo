variable "chart" {
  type = object({
    repo    = string
    name    = string
    version = string
  })
  description = "Chart do Argo CD, como em versions.lock.yaml (components.argo-cd.chart)."
}

variable "images" {
  type = list(object({
    repo   = string
    tag    = string
    digest = string
  }))
  description = "Imagens do Argo CD e do cache (Valkey) com digest, como em versions.lock.yaml."

  validation {
    condition     = length([for i in var.images : i if endswith(i.repo, "/argocd")]) == 1 && length([for i in var.images : i if endswith(i.repo, "/valkey")]) == 1
    error_message = "images precisa da imagem do Argo CD (…/argocd) e do Valkey (…/valkey)."
  }

  validation {
    condition     = alltrue([for i in var.images : can(regex("^sha256:[a-f0-9]{64}$", i.digest))])
    error_message = "Toda imagem precisa de digest sha256."
  }
}

variable "namespace" {
  type        = string
  description = "Namespace já criado pelo k8s-base."
  default     = "argocd"
}

variable "domain" {
  type        = string
  description = "Hostname público do Argo CD, servido pelo Envoy Gateway (ex.: argocd.lakehouse.localtest.me)."
}

variable "git_repo_url" {
  type        = string
  description = "Repositório Git de onde o Argo CD sincroniza a plataforma (HTTPS, público)."

  validation {
    condition     = can(regex("^https://", var.git_repo_url))
    error_message = "git_repo_url deve ser uma URL HTTPS."
  }
}

variable "git_revision" {
  type        = string
  description = "Revisão sincronizada pelo Argo CD: o SHA do commit testado (make up usa o HEAD já publicado)."

  validation {
    condition     = length(var.git_revision) > 0
    error_message = "git_revision não pode ser vazio."
  }
}

variable "profile" {
  type        = string
  description = "Perfil de subida: escolhe gitops/profiles/<profile>.yaml."

  validation {
    condition     = contains(["min", "full"], var.profile)
    error_message = "profile deve ser min ou full."
  }
}

variable "env" {
  type        = string
  description = "Ambiente: escolhe gitops/values/<env>/."
  default     = "dev"

  validation {
    condition     = contains(["dev", "prod"], var.env)
    error_message = "env deve ser dev ou prod."
  }
}

variable "chart_repos" {
  description = "Repositórios de charts Helm (do versions.lock.yaml) que o AppProject lakehouse aceita como origem."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for r in var.chart_repos : !strcontains(r, "*")])
    error_message = "chart_repos não aceita curingas: liste cada repositório."
  }
}

variable "destination_namespaces" {
  description = "Namespaces onde as apps do AppProject lakehouse podem ser implantadas (além do namespace do Argo CD)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for n in var.destination_namespaces : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", n))])
    error_message = "destination_namespaces precisa de nomes DNS-label."
  }
}

variable "local_admin_enabled" {
  type        = bool
  description = "Mantém o usuário local admin. Com SSO pelo Keycloak fica false (SEG-02); o break-glass é o kubectl no contexto kind-lakehouse."
  default     = false
}

variable "oidc_group_roles" {
  type        = map(string)
  description = "Grupo do Keycloak (claim groups) -> papel do Argo CD: role:admin ou role:viewer (leitura, sem logs de pod). Grupos fora do mapa não têm acesso."
  default     = {}

  validation {
    condition     = alltrue([for r in values(var.oidc_group_roles) : contains(["role:admin", "role:viewer"], r)])
    error_message = "oidc_group_roles aceita só role:admin ou role:viewer."
  }
}

variable "gateway_egress" {
  type = object({
    namespace = string
    port      = number
  })
  description = "Proxy do Envoy Gateway que publica o Keycloak: o argocd-server valida o emissor OIDC pela URL pública. null desliga."
  default     = null
}

variable "extra_ca_configmap" {
  type        = string
  description = "ConfigMap (no namespace do Argo CD) com CAs extras confiadas pelo argocd-server, ex.: a CA de Dev que assina o Keycloak. null desliga."
  default     = null

  validation {
    condition     = var.extra_ca_configmap == null || can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.extra_ca_configmap))
    error_message = "extra_ca_configmap deve ser um nome DNS-1123 válido."
  }
}
