mock_provider "helm" {}

variables {
  chart           = { repo = "https://helm.cilium.io", name = "cilium", version = "1.20.5" }
  api_server_host = "lakehouse-control-plane"
  images = [
    { repo = "quay.io/cilium/cilium", tag = "v1.20.5", digest = "sha256:aa72499f075ad729947ea91b026218aceba24f1a8e4534bf36b8368c7c561526" },
    { repo = "quay.io/cilium/operator-generic", tag = "v1.20.5", digest = "sha256:c6e7de6665aa9701db86c4fe46828a75a0d167afe084a9ffb5bce34b2c4fa8c4" },
  ]
}

run "substitui_kube_proxy_e_aponta_o_apiserver" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.cilium.values[0]).kubeProxyReplacement == true
    error_message = "O Cilium deve substituir o kube-proxy (o Kind sobe sem ele)."
  }

  assert {
    condition     = yamldecode(helm_release.cilium.values[0]).k8sServiceHost == "lakehouse-control-plane"
    error_message = "Sem kube-proxy, o Cilium precisa do host do apiserver."
  }
}

run "imagens_fixadas_por_digest" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.cilium.values[0]).image.useDigest == true && yamldecode(helm_release.cilium.values[0]).operator.image.useDigest == true
    error_message = "Agente e operador devem usar digest."
  }

  assert {
    condition     = yamldecode(helm_release.cilium.values[0]).operator.image.repository == "quay.io/cilium/operator"
    error_message = "O chart acrescenta -generic; o repositório passado deve ser quay.io/cilium/operator."
  }
}

run "networkpolicy_seleciona_nos" {
  command = plan

  assert {
    condition     = contains(yamldecode(helm_release.cilium.values[0]).policyCIDRMatchMode, "nodes")
    error_message = "policyCIDRMatchMode=nodes é necessário para liberar o apiserver por NetworkPolicy."
  }
}

run "rejeita_imagem_sem_digest" {
  command = plan

  variables {
    images = [
      { repo = "quay.io/cilium/cilium", tag = "v1.20.5", digest = "" },
      { repo = "quay.io/cilium/operator-generic", tag = "v1.20.5", digest = "" },
    ]
  }

  expect_failures = [var.images]
}
