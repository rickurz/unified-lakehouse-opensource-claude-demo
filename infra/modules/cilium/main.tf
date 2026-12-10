# Cilium como CNI e substituto do kube-proxy (doc 1.20: installation/kind e kubeproxy-free).
# Roda em kube-system com privilégios: exceção ao PSS restricted inerente a um CNI (ADR 0002).

locals {
  agent    = one([for i in var.images : i if endswith(i.repo, "/cilium")])
  operator = one([for i in var.images : i if endswith(i.repo, "/operator-generic")])

  values = {
    kubeProxyReplacement = true
    k8sServiceHost       = var.api_server_host
    k8sServicePort       = var.api_server_port

    ipam = { mode = "kubernetes" }

    # Faz ipBlock de NetworkPolicy selecionar os nós, necessário para liberar o
    # kube-apiserver (rede do host) com NetworkPolicy padrão do Kubernetes.
    policyCIDRMatchMode = ["nodes"]

    image = {
      repository = local.agent.repo
      tag        = local.agent.tag
      digest     = local.agent.digest
      useDigest  = true
      pullPolicy = "IfNotPresent"
    }

    resources = {
      requests = { cpu = "100m", memory = "256Mi" }
      limits   = { cpu = "2", memory = "1Gi" }
    }
    initResources = {
      requests = { cpu = "10m", memory = "32Mi" }
      limits   = { cpu = "500m", memory = "128Mi" }
    }

    operator = {
      replicas = var.operator_replicas
      image = {
        # O chart acrescenta o sufixo "-generic" ao repositório.
        repository    = trimsuffix(local.operator.repo, "-generic")
        tag           = local.operator.tag
        genericDigest = local.operator.digest
        useDigest     = true
        pullPolicy    = "IfNotPresent"
      }
      resources = {
        requests = { cpu = "50m", memory = "128Mi" }
        limits   = { cpu = "500m", memory = "256Mi" }
      }
    }

    # Proxy L7 embutido no agente: evita o DaemonSet cilium-envoy, que o perfil min não usa.
    envoy = { enabled = false }

    hubble = {
      enabled = true
      relay   = { enabled = false }
      ui      = { enabled = false }
    }
  }
}

resource "helm_release" "cilium" {
  name       = "cilium"
  namespace  = "kube-system"
  repository = var.chart.repo
  chart      = var.chart.name
  version    = var.chart.version

  values = [yamlencode(local.values)]

  wait    = true
  timeout = 600
}
