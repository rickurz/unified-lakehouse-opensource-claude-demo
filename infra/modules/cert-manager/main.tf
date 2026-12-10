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

# O kube-apiserver (rede do nó) chama o webhook de admissão na porta 10250.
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
      dynamic "from" {
        for_each = var.apiserver_cidrs
        content {
          ip_block {
            cidr = from.value
          }
        }
      }
      ports {
        port     = "10250"
        protocol = "TCP"
      }
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.apiserver_cidrs) > 0
      error_message = "O webhook precisa de apiserver_cidrs (sub-rede dos nós) para aceitar o kube-apiserver."
    }
  }
}
