mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  apiserver_cidrs = ["172.18.0.0/16"]
  chart           = { repo = "https://charts.jetstack.io", name = "cert-manager", version = "v1.21.3" }
  images = [
    { repo = "quay.io/jetstack/cert-manager-controller", tag = "v1.21.3", digest = "sha256:9f4f96a33c7774cef24466fcd85031997531a03a8d117f151126baa8d1290dcc" },
    { repo = "quay.io/jetstack/cert-manager-webhook", tag = "v1.21.3", digest = "sha256:055ac8e9de6a0ba6763794838fe38944acc650f68ebe1b01dd8be079e580f458" },
    { repo = "quay.io/jetstack/cert-manager-cainjector", tag = "v1.21.3", digest = "sha256:083d0e906f8eb44e255fe4ff817ae54e49f9ed82e22f1011bb4e9e4f4b8a641f" },
    { repo = "quay.io/jetstack/cert-manager-startupapicheck", tag = "v1.21.3", digest = "sha256:1c519d4afca1413d1e4ccd78bdc756184418ab55a34569a3b3de39d32f9974e1" },
  ]
}

run "instala_crds_e_fixa_digests" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.cert_manager.values[0]).crds.enabled == true
    error_message = "As CRDs do cert-manager devem ser instaladas pelo chart."
  }

  assert {
    condition = alltrue([
      for c in ["webhook", "cainjector", "startupapicheck"] :
      startswith(yamldecode(helm_release.cert_manager.values[0])[c].image.digest, "sha256:")
    ]) && startswith(yamldecode(helm_release.cert_manager.values[0]).image.digest, "sha256:")
    error_message = "Todas as imagens do cert-manager devem estar fixadas por digest."
  }
}

run "todo_container_tem_requests_e_limits" {
  command = plan

  assert {
    condition = alltrue([
      for r in [
        yamldecode(helm_release.cert_manager.values[0]).resources,
        yamldecode(helm_release.cert_manager.values[0]).webhook.resources,
        yamldecode(helm_release.cert_manager.values[0]).cainjector.resources,
      ] : can(r.requests.cpu) && can(r.limits.memory)
    ])
    error_message = "Todo componente precisa de requests e limits."
  }
}

run "webhook_aberto_so_na_porta_10250" {
  command = plan

  assert {
    condition     = one(kubernetes_network_policy_v1.webhook_from_apiserver.spec[0].ingress[0].ports).port == "10250"
    error_message = "A liberação de entrada do webhook deve se limitar à porta 10250."
  }
}

run "rejeita_imagens_incompletas" {
  command = plan

  variables {
    images = [
      { repo = "quay.io/jetstack/cert-manager-controller", tag = "v1.21.3", digest = "sha256:9f4f96a33c7774cef24466fcd85031997531a03a8d117f151126baa8d1290dcc" },
    ]
  }

  expect_failures = [var.images]
}
