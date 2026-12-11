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

# Webhooks chamados pelo kube-apiserver (rede do nó). Pelo túnel do Cilium a origem é o IP
# cilium_host do nó, fora da sub-rede dos nós; com policyCIDRMatchMode=nodes, 0.0.0.0/0 casa
# pela identidade do nó e a porta restringe a liberação (mesma exceção do cert-manager, ADR 0002).
#trivy:ignore:KUBE-0001
resource "kubernetes_network_policy_v1" "allow_webhooks" {
  for_each = { for name, ns in var.namespaces : name => ns if length(ns.webhook_ports) > 0 }

  metadata {
    name      = "allow-webhooks-from-apiserver"
    namespace = kubernetes_namespace_v1.this[each.key].metadata[0].name
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress"]

    ingress {
      from {
        ip_block {
          cidr = "0.0.0.0/0"
        }
      }
      dynamic "ports" {
        for_each = each.value.webhook_ports
        content {
          port     = tostring(ports.value)
          protocol = "TCP"
        }
      }
    }
  }
}

locals {
  domain_regex = replace(try(var.gateway_dns.domain, ""), ".", "\\.")

  # Corefile padrão do kubeadm (Kind) mais o rewrite do domínio do Gateway.
  corefile = <<-COREFILE
    .:53 {
        errors
        health {
           lameduck 5s
        }
        ready
        rewrite stop {
            name regex (.+\.)?${local.domain_regex}\.$ ${try(var.gateway_dns.service, "")}.
            answer auto
        }
        kubernetes cluster.local in-addr.arpa ip6.arpa {
           pods insecure
           fallthrough in-addr.arpa ip6.arpa
           ttl 30
        }
        prometheus :9153
        forward . /etc/resolv.conf {
           max_concurrent 1000
        }
        cache 30
        loop
        reload
        loadbalance
    }
  COREFILE
}

# O ConfigMap é do kubeadm; o plugin reload do CoreDNS aplica a mudança sem reiniciar.
resource "kubernetes_config_map_v1_data" "coredns" {
  count = var.gateway_dns == null ? 0 : 1

  metadata {
    name      = "coredns"
    namespace = "kube-system"
  }

  data          = { Corefile = local.corefile }
  force         = true
  field_manager = "opentofu-k8s-base"
}
