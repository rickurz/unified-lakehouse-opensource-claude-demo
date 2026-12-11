# OpenBao em modo dev (Kind): armazenamento em memória, sem unseal. O token raiz é gerado aqui,
# guardado num Secret do namespace openbao (só administradores do cluster leem) e usado pela
# stack secrets para configurar KV, Kubernetes auth e políticas (SEG-11). Prod: HA + KMS (F9).

locals {
  image = one([for i in var.images : i if endswith(i.repo, "/openbao")])
  # O chart monta <registry>/<repository>:<tag>.
  repo_parts = split("/", local.image.repo)

  values = {
    injector = { enabled = false }
    csi      = { enabled = false }
    ui       = { enabled = false }

    server = {
      image = {
        registry   = local.repo_parts[0]
        repository = join("/", slice(local.repo_parts, 1, length(local.repo_parts)))
        tag        = "${local.image.tag}@${local.image.digest}"
      }
      dev          = { enabled = var.mode == "dev" }
      dataStorage  = { enabled = false }
      auditStorage = { enabled = false }

      resources = {
        requests = { cpu = "50m", memory = "128Mi" }
        limits   = { cpu = "500m", memory = "256Mi" }
      }

      readinessProbe = { enabled = true }
      livenessProbe = {
        enabled             = true
        path                = "/v1/sys/health?standbyok=true"
        initialDelaySeconds = 10
      }

      statefulSet = {
        securityContext = {
          pod = {
            runAsNonRoot   = true
            runAsUser      = 100
            runAsGroup     = 1000
            fsGroup        = 1000
            seccompProfile = { type = "RuntimeDefault" }
          }
          container = {
            allowPrivilegeEscalation = false
            readOnlyRootFilesystem   = true
            capabilities             = { drop = ["ALL"] }
          }
        }
      }
    }
  }
}

resource "random_password" "root_token" {
  length  = 40
  special = false
}

resource "kubernetes_secret_v1" "root_token" {
  metadata {
    name      = "openbao-root-token"
    namespace = var.namespace
    labels    = { "app.kubernetes.io/managed-by" = "opentofu" }
  }

  data = { token = random_password.root_token.result }
}

resource "helm_release" "openbao" {
  name       = "openbao"
  namespace  = var.namespace
  repository = var.chart.repo
  chart      = var.chart.name
  version    = var.chart.version

  values = [yamlencode(local.values)]

  set_sensitive = [{
    name  = "server.dev.devRootToken"
    value = random_password.root_token.result
  }]

  wait    = true
  timeout = 300

  depends_on = [kubernetes_network_policy_v1.api_from_clients]
}

# Entrada na API (8200) só dos namespaces clientes (External Secrets).
resource "kubernetes_network_policy_v1" "api_from_clients" {
  metadata {
    name      = "allow-api-from-clients"
    namespace = var.namespace
  }

  spec {
    pod_selector {
      match_labels = { "app.kubernetes.io/name" = "openbao" }
    }
    policy_types = ["Ingress"]

    ingress {
      dynamic "from" {
        for_each = var.client_namespaces
        content {
          namespace_selector {
            match_labels = { "kubernetes.io/metadata.name" = from.value }
          }
        }
      }
      ports {
        port     = "8200"
        protocol = "TCP"
      }
    }
  }
}
