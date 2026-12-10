mock_provider "kubernetes" {}

variables {
  namespaces = {
    argocd       = { allow_apiserver_egress = true }
    cert-manager = { allow_apiserver_egress = true }
    demo         = {}
  }
  registry_host   = "localhost:5001"
  apiserver_cidrs = ["172.18.0.0/16"]
}

run "namespaces_restricted_por_padrao" {
  command = plan

  assert {
    condition = alltrue([
      for ns in kubernetes_namespace_v1.this : ns.metadata[0].labels["pod-security.kubernetes.io/enforce"] == "restricted"
    ])
    error_message = "Todo namespace deve aplicar PSS restricted por padrão (SEG-13)."
  }
}

run "todo_namespace_tem_default_deny_de_ingress_e_egress" {
  command = plan

  assert {
    condition     = length(kubernetes_network_policy_v1.default_deny) == 3
    error_message = "Todo namespace precisa de uma NetworkPolicy default-deny (SEG-14)."
  }

  assert {
    condition = alltrue([
      for np in kubernetes_network_policy_v1.default_deny :
      toset(np.spec[0].policy_types) == toset(["Ingress", "Egress"]) && length(np.spec[0].ingress) == 0 && length(np.spec[0].egress) == 0
    ])
    error_message = "O default-deny precisa bloquear ingress e egress sem nenhuma regra de liberação."
  }
}

run "apiserver_liberado_so_onde_pedido" {
  command = plan

  assert {
    condition     = toset(keys(kubernetes_network_policy_v1.allow_apiserver)) == toset(["argocd", "cert-manager"])
    error_message = "A saída para o kube-apiserver só deve existir nos namespaces que pedem."
  }

  assert {
    condition = alltrue([
      for np in kubernetes_network_policy_v1.allow_apiserver : one(np.spec[0].egress[0].ports).port == "6443"
    ])
    error_message = "A liberação do apiserver deve se limitar à porta 6443."
  }
}

run "configmap_do_registro_local" {
  command = plan

  assert {
    condition     = length(kubernetes_config_map_v1.local_registry_hosting) == 1
    error_message = "O ConfigMap local-registry-hosting deve existir quando registry_host é informado."
  }
}

run "rejeita_nivel_pss_invalido" {
  command = plan

  variables {
    namespaces = { demo = { pod_security = "unrestricted" } }
  }

  expect_failures = [var.namespaces]
}

run "rejeita_namespace_do_sistema" {
  command = plan

  variables {
    namespaces = { kube-system = {} }
  }

  expect_failures = [var.namespaces]
}

run "apiserver_so_na_subrede_dos_nos" {
  command = plan

  assert {
    condition = alltrue([
      for np in kubernetes_network_policy_v1.allow_apiserver : one(np.spec[0].egress[0].to).ip_block[0].cidr == "172.18.0.0/16"
    ])
    error_message = "A saída para o apiserver se limita à sub-rede dos nós."
  }
}

run "rejeita_cidr_aberto" {
  command = plan

  variables {
    apiserver_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.apiserver_cidrs]
}
