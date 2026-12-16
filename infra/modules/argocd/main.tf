# Argo CD (camada 1) e a Application raiz que liga o app-of-apps de gitops/apps (camada 2).
# Sem Dex: o login OIDC vai direto ao Keycloak a partir da F2. TLS termina no Envoy Gateway.

locals {
  argocd = one([for i in var.images : i if endswith(i.repo, "/argocd")])
  valkey = one([for i in var.images : i if endswith(i.repo, "/valkey")])

  # Sem isto, o Argo CD (>= 1.8) não avalia a saúde de Applications filhas e as sync waves
  # do app-of-apps não esperam uma app ficar Healthy antes da próxima.
  application_health_lua = <<-LUA
    hs = {}
    hs.status = "Progressing"
    hs.message = ""
    if obj.status ~= nil and obj.status.health ~= nil then
      hs.status = obj.status.health.status
      if obj.status.health.message ~= nil then
        hs.message = obj.status.health.message
      end
    end
    return hs
  LUA

  small = {
    requests = { cpu = "50m", memory = "64Mi" }
    limits   = { cpu = "500m", memory = "256Mi" }
  }
  tiny = {
    requests = { cpu = "10m", memory = "32Mi" }
    limits   = { cpu = "100m", memory = "64Mi" }
  }

  values = {
    global = {
      domain = var.domain
      image = {
        repository = local.argocd.repo
        tag        = "${local.argocd.tag}@${local.argocd.digest}"
      }
      # As políticas do chart liberam ingress de qualquer origem no argocd-server
      # (ingress: [{}]). O namespace já tem default-deny + same-namespace (k8s-base) e a
      # entrada vem só do Envoy (gitops/charts/platform-ingress).
      networkPolicy = { create = false }
    }

    configs = {
      params = { "server.insecure" = true }
      cm = {
        "admin.enabled"                                          = var.local_admin_enabled
        "resource.customizations.health.argoproj.io_Application" = local.application_health_lua
      }
      # O oidc.config (emissor, client e CA de Dev) é escrito pela stack config, que conhece o
      # Keycloak; aqui fica só a autorização, sem acesso por padrão (SEG-02).
      rbac = {
        "policy.default" = ""
        "policy.csv" = join("\n", concat(
          # role:viewer: leitura sem logs de pod. O role:readonly embutido inclui logs, e o do Trino
          # tem o texto das queries de todos os usuários (ADR 0005).
          [for r in ["applications", "applicationsets"] : "p, role:viewer, ${r}, get, */*, allow"],
          [for r in ["projects", "repositories", "clusters"] : "p, role:viewer, ${r}, get, *, allow"],
          [for g, r in var.oidc_group_roles : "g, ${g}, ${r}"],
        ))
        scopes = "[groups]"
      }
    }

    dex           = { enabled = false }
    notifications = { enabled = false }

    controller = {
      resources = {
        requests = { cpu = "100m", memory = "256Mi" }
        limits   = { cpu = "1", memory = "1Gi" }
      }
      livenessProbe = { enabled = true }
    }

    server = {
      resources = local.small
      # CA extra no trust store do Go (SSL_CERT_DIR soma diretórios ao /etc/ssl/certs). O
      # rootCA do oidc.config vale para o login, mas a validação da sessão (3.6) cria outro
      # cliente HTTP que só usa o trust store do sistema. O ConfigMap vem da stack config.
      env = var.extra_ca_configmap == null ? [] : [
        { name = "SSL_CERT_DIR", value = "/etc/ssl/certs:/app/extra-ca" },
      ]
      volumes = var.extra_ca_configmap == null ? [] : [
        { name = "extra-ca", configMap = { name = var.extra_ca_configmap, optional = true } },
      ]
      volumeMounts = var.extra_ca_configmap == null ? [] : [
        { name = "extra-ca", mountPath = "/app/extra-ca", readOnly = true },
      ]
    }

    repoServer = {
      resources = {
        requests = { cpu = "50m", memory = "128Mi" }
        limits   = { cpu = "1", memory = "512Mi" }
      }
      copyutil = { resources = local.tiny }
    }

    # ApplicationSets não são usados (ADR 0002): o controlador fica com 0 réplicas.
    applicationSet = {
      replicas  = 0
      resources = local.small
    }

    redisSecretInit = { resources = local.tiny }

    redis = {
      image = {
        repository = local.valkey.repo
        tag        = "${local.valkey.tag}@${local.valkey.digest}"
      }
      exporter       = { enabled = false }
      resources      = local.small
      readinessProbe = { enabled = true }
      livenessProbe  = { enabled = true }
    }
  }
}

resource "helm_release" "argocd" {
  name       = "argocd"
  namespace  = var.namespace
  repository = var.chart.repo
  chart      = var.chart.name
  version    = var.chart.version

  values = [yamlencode(local.values)]

  wait    = true
  timeout = 600

  depends_on = [kubernetes_network_policy_v1.repo_server_egress]
}

# O repo-server busca o Git e os charts Helm (HTTPS) fora do cluster: destino na internet,
# sem CIDR fixo. Exceção registrada no ADR 0002; vira CiliumNetworkPolicy toFQDNs na F9.
#trivy:ignore:KUBE-0002
resource "kubernetes_network_policy_v1" "repo_server_egress" {
  metadata {
    name      = "allow-repo-server-https-egress"
    namespace = var.namespace
  }

  spec {
    pod_selector {
      match_labels = { "app.kubernetes.io/name" = "argocd-repo-server" }
    }
    policy_types = ["Egress"]

    egress {
      to {
        ip_block {
          cidr = "0.0.0.0/0"
        }
      }
      ports {
        port     = "443"
        protocol = "TCP"
      }
    }
  }
}

# Chart local com a Application raiz: um release separado porque o CRD Application
# só existe depois do release do Argo CD.
resource "helm_release" "root_app" {
  name      = "lakehouse-root"
  namespace = var.namespace
  chart     = "${path.module}/charts/root-app"

  values = [yamlencode({
    git     = { repoURL = var.git_repo_url, revision = var.git_revision }
    profile = var.profile
    env     = var.env
    project = {
      sourceRepos           = distinct(concat([var.git_repo_url], var.chart_repos))
      destinationNamespaces = var.destination_namespaces
    }
  })]

  depends_on = [helm_release.argocd]
}

# Saída do argocd-server para o proxy do Envoy (HTTPS do Keycloak, via rewrite do CoreDNS).
resource "kubernetes_network_policy_v1" "server_to_gateway" {
  count = var.gateway_egress == null ? 0 : 1

  metadata {
    name      = "allow-server-to-gateway"
    namespace = var.namespace
  }

  spec {
    pod_selector {
      match_labels = { "app.kubernetes.io/name" = "argocd-server" }
    }
    policy_types = ["Egress"]

    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = var.gateway_egress.namespace }
        }
        pod_selector {
          match_labels = {
            "app.kubernetes.io/component"  = "proxy"
            "app.kubernetes.io/managed-by" = "envoy-gateway"
          }
        }
      }
      ports {
        port     = tostring(var.gateway_egress.port)
        protocol = "TCP"
      }
    }
  }
}
