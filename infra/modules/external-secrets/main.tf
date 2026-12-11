# External Secrets Operator: materializa Secrets Kubernetes a partir do OpenBao (SEG-11).
# Cada namespace tem o próprio SecretStore com Kubernetes auth e uma policy que só lê o caminho
# dele (stack secrets); não há ClusterSecretStore. Sem webhook e sem cert-controller no Kind:
# menos 2 pods, e as CRDs ficam sem conversão por webhook (exigência do chart).

locals {
  image = one([for i in var.images : i if endswith(i.repo, "/external-secrets")])

  values = {
    installCRDs = true
    crds        = { conversion = { enabled = false } }

    image = {
      repository = local.image.repo
      tag        = "${local.image.tag}@${local.image.digest}"
    }

    # Só SecretStore/ExternalSecret por namespace: nada de recursos de escopo de cluster.
    processClusterStore          = false
    processClusterExternalSecret = false
    processClusterPushSecret     = false
    processPushSecret            = false

    webhook        = { create = false }
    certController = { create = false }
    serviceMonitor = { enabled = false }

    podSecurityContext = {
      enabled        = true
      runAsNonRoot   = true
      seccompProfile = { type = "RuntimeDefault" }
    }
    securityContext = {
      enabled                  = true
      allowPrivilegeEscalation = false
      readOnlyRootFilesystem   = true
      runAsNonRoot             = true
      capabilities             = { drop = ["ALL"] }
      seccompProfile           = { type = "RuntimeDefault" }
    }

    # Desligadas por padrão no chart; servem /healthz e /readyz na porta "live" (8082).
    livenessProbe  = { enabled = true }
    readinessProbe = { enabled = true }

    resources = {
      requests = { cpu = "20m", memory = "64Mi" }
      limits   = { cpu = "500m", memory = "256Mi" }
    }
  }
}

resource "helm_release" "external_secrets" {
  name       = "external-secrets"
  namespace  = var.namespace
  repository = var.chart.repo
  chart      = var.chart.name
  version    = var.chart.version

  values = [yamlencode(local.values)]

  wait    = true
  timeout = 300

  depends_on = [kubernetes_network_policy_v1.egress_openbao]
}

# Saída do controlador só para a API do OpenBao (o apiserver vem do k8s-base).
resource "kubernetes_network_policy_v1" "egress_openbao" {
  metadata {
    name      = "allow-egress-openbao"
    namespace = var.namespace
  }

  spec {
    pod_selector {
      match_labels = { "app.kubernetes.io/name" = "external-secrets" }
    }
    policy_types = ["Egress"]

    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = var.openbao.namespace }
        }
        pod_selector {
          match_labels = { "app.kubernetes.io/name" = "openbao" }
        }
      }
      ports {
        port     = tostring(var.openbao.port)
        protocol = "TCP"
      }
    }
  }
}
