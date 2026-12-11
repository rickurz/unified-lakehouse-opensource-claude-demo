mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "random" {}

variables {
  chart = { repo = "https://openbao.github.io/openbao-helm", name = "openbao", version = "0.30.8" }
  images = [
    { repo = "quay.io/openbao/openbao", tag = "2.7.3", digest = "sha256:ba4b133eb9586630024e71a617e66f37f29cc3534cdd46a6233e098ceded8dc9" },
  ]
}

run "modo_dev_com_imagem_fixada" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.openbao.values[0]).server.dev.enabled == true
    error_message = "No Kind o OpenBao roda em modo dev (PRD, Dev x Prod)."
  }

  assert {
    condition = (
      yamldecode(helm_release.openbao.values[0]).server.image.registry == "quay.io" &&
      yamldecode(helm_release.openbao.values[0]).server.image.repository == "openbao/openbao" &&
      endswith(yamldecode(helm_release.openbao.values[0]).server.image.tag, "@sha256:ba4b133eb9586630024e71a617e66f37f29cc3534cdd46a6233e098ceded8dc9")
    )
    error_message = "A imagem do OpenBao deve vir do lock, com digest."
  }
}

run "token_raiz_nao_vai_nos_values" {
  command = plan

  assert {
    condition     = !strcontains(helm_release.openbao.values[0], "devRootToken")
    error_message = "O token raiz não pode ir nos values em texto claro; só via set_sensitive."
  }

  assert {
    condition     = [for s in helm_release.openbao.set_sensitive : s.name] == ["server.dev.devRootToken"]
    error_message = "O token raiz gerado deve ser passado ao chart como valor sensível."
  }
}

run "pss_restricted_e_recursos" {
  command = plan

  assert {
    condition = (
      yamldecode(helm_release.openbao.values[0]).server.statefulSet.securityContext.container.capabilities.drop == ["ALL"] &&
      yamldecode(helm_release.openbao.values[0]).server.statefulSet.securityContext.container.readOnlyRootFilesystem == true &&
      yamldecode(helm_release.openbao.values[0]).server.statefulSet.securityContext.pod.runAsNonRoot == true
    )
    error_message = "O servidor precisa do securityContext do PSS restricted."
  }

  assert {
    condition     = yamldecode(helm_release.openbao.values[0]).server.resources.limits.memory != null && yamldecode(helm_release.openbao.values[0]).server.livenessProbe.enabled == true
    error_message = "O servidor precisa de limits e livenessProbe."
  }

  assert {
    condition     = yamldecode(helm_release.openbao.values[0]).injector.enabled == false
    error_message = "O injector não é usado (segredos chegam via External Secrets)."
  }
}

run "api_so_para_clientes_declarados" {
  command = plan

  assert {
    condition     = [for f in kubernetes_network_policy_v1.api_from_clients.spec[0].ingress[0].from : f.namespace_selector[0].match_labels["kubernetes.io/metadata.name"]] == ["external-secrets"]
    error_message = "Só o namespace external-secrets chama a API do OpenBao."
  }
}

run "rejeita_modo_diferente_de_dev" {
  command = plan

  variables {
    mode = "ha"
  }

  expect_failures = [var.mode]
}
