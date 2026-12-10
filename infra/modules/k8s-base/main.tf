# Namespaces com Pod Security Admission e NetworkPolicy default-deny (SEG-13, SEG-14).
# Liberações específicas de cada componente ficam no módulo ou chart do componente.

locals {
  psa_version = "latest"
  apiserver_namespaces = {
    for name, ns in var.namespaces : name => ns if ns.allow_apiserver_egress
  }
}

resource "kubernetes_namespace_v1" "this" {
  for_each = var.namespaces

  metadata {
    name = each.key
    labels = {
      "app.kubernetes.io/managed-by"               = "opentofu"
      "pod-security.kubernetes.io/enforce"         = each.value.pod_security
      "pod-security.kubernetes.io/enforce-version" = local.psa_version
      "pod-security.kubernetes.io/audit"           = each.value.pod_security
      "pod-security.kubernetes.io/audit-version"   = local.psa_version
      "pod-security.kubernetes.io/warn"            = each.value.pod_security
      "pod-security.kubernetes.io/warn-version"    = local.psa_version
    }
  }
}

resource "kubernetes_network_policy_v1" "default_deny" {
  for_each = var.namespaces

  metadata {
    name      = "default-deny"
    namespace = kubernetes_namespace_v1.this[each.key].metadata[0].name
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]
  }
}

resource "kubernetes_network_policy_v1" "allow_dns" {
  for_each = var.namespaces

  metadata {
    name      = "allow-dns-egress"
    namespace = kubernetes_namespace_v1.this[each.key].metadata[0].name
  }

  spec {
    pod_selector {}
    policy_types = ["Egress"]

    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = "kube-system" }
        }
        pod_selector {
          match_labels = { "k8s-app" = "kube-dns" }
        }
      }
      ports {
        port     = "53"
        protocol = "UDP"
      }
      ports {
        port     = "53"
        protocol = "TCP"
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "allow_same_namespace" {
  for_each = var.namespaces

  metadata {
    name      = "allow-same-namespace"
    namespace = kubernetes_namespace_v1.this[each.key].metadata[0].name
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]

    ingress {
      from {
        pod_selector {}
      }
    }

    egress {
      to {
        pod_selector {}
      }
    }
  }
}

# O kube-apiserver roda na rede do nó. Com o Cilium em policyCIDRMatchMode=nodes,
# um ipBlock seleciona os nós: a liberação vale só para a sub-rede dos nós e a porta 6443.
resource "kubernetes_network_policy_v1" "allow_apiserver" {
  for_each = local.apiserver_namespaces

  metadata {
    name      = "allow-apiserver-egress"
    namespace = kubernetes_namespace_v1.this[each.key].metadata[0].name
  }

  spec {
    pod_selector {}
    policy_types = ["Egress"]

    egress {
      dynamic "to" {
        for_each = var.apiserver_cidrs
        content {
          ip_block {
            cidr = to.value
          }
        }
      }
      ports {
        port     = "6443"
        protocol = "TCP"
      }
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.apiserver_cidrs) > 0
      error_message = "allow_apiserver_egress exige apiserver_cidrs (sub-rede dos nós)."
    }
  }
}

# Documenta o registro local para ferramentas (KEP-1755), como na doc do kind.
resource "kubernetes_config_map_v1" "local_registry_hosting" {
  count = var.registry_host == null ? 0 : 1

  metadata {
    name      = "local-registry-hosting"
    namespace = "kube-public"
  }

  data = {
    "localRegistryHosting.v1" = <<-YAML
      host: "${var.registry_host}"
      help: "https://kind.sigs.k8s.io/docs/user/local-registry/"
    YAML
  }
}
