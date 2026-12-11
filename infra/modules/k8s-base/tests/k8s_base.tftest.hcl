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

run "webhooks_liberados_so_nas_portas_declaradas" {
  command = plan

  variables {
    namespaces = {
      cnpg-system = { allow_apiserver_egress = true, webhook_ports = [9443] }
      demo        = {}
    }
  }

  assert {
    condition     = keys(kubernetes_network_policy_v1.allow_webhooks) == ["cnpg-system"]
    error_message = "Só namespaces com webhook_ports recebem a liberação do kube-apiserver."
  }

  assert {
    condition     = [for p in kubernetes_network_policy_v1.allow_webhooks["cnpg-system"].spec[0].ingress[0].ports : p.port] == ["9443"]
    error_message = "A liberação de webhook deve se limitar às portas declaradas."
  }
}

run "webhook_em_porta_privilegiada_e_recusado" {
  command = plan

  variables {
    namespaces = { demo = { webhook_ports = [443] } }
  }

  expect_failures = [var.namespaces]
}

run "coredns_reescreve_o_dominio_do_gateway" {
  command = plan

  variables {
    gateway_dns = {
      domain  = "lakehouse.localtest.me"
      service = "lakehouse-gateway.envoy-gateway-system.svc.cluster.local"
    }
  }

  assert {
    condition     = strcontains(kubernetes_config_map_v1_data.coredns[0].data["Corefile"], "name regex (.+\\.)?lakehouse\\.localtest\\.me\\.$ lakehouse-gateway.envoy-gateway-system.svc.cluster.local.")
    error_message = "O Corefile precisa reescrever *.lakehouse.localtest.me para o Service do Gateway."
  }

  assert {
    condition     = strcontains(kubernetes_config_map_v1_data.coredns[0].data["Corefile"], "kubernetes cluster.local")
    error_message = "O Corefile precisa manter o plugin kubernetes."
  }
}

run "sem_gateway_dns_o_coredns_fica_intacto" {
  command = plan

  assert {
    condition     = length(kubernetes_config_map_v1_data.coredns) == 0
    error_message = "Sem gateway_dns o ConfigMap do CoreDNS não é tocado."
  }
}
