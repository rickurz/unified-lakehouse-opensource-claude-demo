mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  chart = { repo = "https://charts.external-secrets.io", name = "external-secrets", version = "2.15.0" }
  images = [
    { repo = "ghcr.io/external-secrets/external-secrets", tag = "v2.15.0", digest = "sha256:6888f243e5f8f7592c6d7fae2a5547c9e33531441b47b53807b9093b25a00e31" },
  ]
}

run "imagem_fixada_e_sem_webhook" {
  command = plan

  assert {
    condition     = endswith(yamldecode(helm_release.external_secrets.values[0]).image.tag, "@sha256:6888f243e5f8f7592c6d7fae2a5547c9e33531441b47b53807b9093b25a00e31")
    error_message = "A imagem do ESO deve vir do lock, com digest."
  }

  assert {
    condition = (
      yamldecode(helm_release.external_secrets.values[0]).webhook.create == false &&
      yamldecode(helm_release.external_secrets.values[0]).crds.conversion.enabled == false
    )
    error_message = "Sem webhook, a conversão de CRDs também precisa estar desligada."
  }
}

run "sem_stores_de_escopo_de_cluster" {
  command = plan

  assert {
    condition = (
      yamldecode(helm_release.external_secrets.values[0]).processClusterStore == false &&
      yamldecode(helm_release.external_secrets.values[0]).processClusterExternalSecret == false
    )
    error_message = "Só SecretStores por namespace: ClusterSecretStore daria a um namespace acesso a segredos de outro."
  }
}

run "pss_restricted_e_recursos" {
  command = plan

  assert {
    condition = (
      yamldecode(helm_release.external_secrets.values[0]).securityContext.readOnlyRootFilesystem == true &&
      yamldecode(helm_release.external_secrets.values[0]).securityContext.capabilities.drop == ["ALL"] &&
      yamldecode(helm_release.external_secrets.values[0]).resources.limits.memory != null &&
      yamldecode(helm_release.external_secrets.values[0]).livenessProbe.enabled == true &&
      yamldecode(helm_release.external_secrets.values[0]).readinessProbe.enabled == true
    )
    error_message = "O controlador precisa do securityContext restricted, limits e probes (o chart as desliga por padrão)."
  }
}

run "saida_so_para_o_openbao" {
  command = plan

  assert {
    condition = (
      kubernetes_network_policy_v1.egress_openbao.spec[0].egress[0].to[0].namespace_selector[0].match_labels["kubernetes.io/metadata.name"] == "openbao" &&
      kubernetes_network_policy_v1.egress_openbao.spec[0].egress[0].ports[0].port == "8200"
    )
    error_message = "O ESO só sai para a API do OpenBao."
  }
}
