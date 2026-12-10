# cert-manager com CRDs. Os emissores (CA de Dev) ficam no chart platform-ingress, sincronizado pelo Argo CD.

locals {
  image = {
    for c in ["controller", "webhook", "cainjector", "startupapicheck"] :
    c => one([for i in var.images : i if endswith(i.repo, "/cert-manager-${c}")])
  }

  small = {
    requests = { cpu = "10m", memory = "64Mi" }
    limits   = { cpu = "500m", memory = "256Mi" }
  }

  values = {
    crds = { enabled = true, keep = true }

    replicaCount = 1
    image        = { repository = local.image.controller.repo, digest = local.image.controller.digest }
    resources    = local.small

    # ServiceMonitor só quando o Prometheus Operator existir (F5).
    prometheus = { enabled = false }

    webhook = {
      replicaCount = 1
      image        = { repository = local.image.webhook.repo, digest = local.image.webhook.digest }
      resources    = local.small
    }

    cainjector = {
      replicaCount = 1
      image        = { repository = local.image.cainjector.repo, digest = local.image.cainjector.digest }
      resources    = local.small
    }

    startupapicheck = {
      image     = { repository = local.image.startupapicheck.repo, digest = local.image.startupapicheck.digest }
      resources = local.small
    }
  }
}

resource "helm_release" "cert_manager" {
  name       = "cert-manager"
  namespace  = var.namespace
  repository = var.chart.repo
  chart      = var.chart.name
  version    = var.chart.version

  values = [yamlencode(local.values)]

  wait    = true
  timeout = 600

  depends_on = [kubernetes_network_policy_v1.webhook_from_apiserver]
}

# O kube-apiserver (rede do nó) chama o webhook de admissão na porta 10250. Pelo túnel do
# Cilium, a origem é o IP interno (cilium_host) do nó, que não está na sub-rede dos nós:
# um CIDR específico não casa. Com policyCIDRMatchMode=nodes, 0.0.0.0/0 casa pela
# identidade do nó; a porta restringe a liberação. O estrito (CiliumNetworkPolicy com
# fromEntities kube-apiserver) fica para a F9 (ADR 0002).
#trivy:ignore:KUBE-0001
resource "kubernetes_network_policy_v1" "webhook_from_apiserver" {
  metadata {
    name      = "allow-webhook-from-apiserver"
    namespace = var.namespace
  }

  spec {
    pod_selector {
      match_labels = { "app.kubernetes.io/component" = "webhook" }
    }
    policy_types = ["Ingress"]

    ingress {
      from {
        ip_block {
          cidr = "0.0.0.0/0"
        }
      }
      ports {
        port     = "10250"
        protocol = "TCP"
      }
    }
  }

}
