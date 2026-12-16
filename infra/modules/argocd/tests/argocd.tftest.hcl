mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  chart        = { repo = "https://argoproj.github.io/argo-helm", name = "argo-cd", version = "10.20.9" }
  domain       = "argocd.lakehouse.localtest.me"
  git_repo_url = "https://github.com/example/lakehouse.git"
  git_revision = "0123456789abcdef0123456789abcdef01234567"
  profile      = "min"
  images = [
    { repo = "quay.io/argoproj/argocd", tag = "v3.6.6", digest = "sha256:f9e5538c04b2939ba54b4b880af4eeefd5cd8a87b4c64c8eb7bafb2e7fa057dc" },
    { repo = "docker.io/valkey/valkey", tag = "9.2.2-alpine", digest = "sha256:f5b61579b758a1fbaba19e06b7d75159a3ef280a7a856d3018aa11fab34447eb" },
  ]
}

run "sem_dex_e_tls_no_gateway" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).dex.enabled == false
    error_message = "O Dex fica desligado: o OIDC vai direto ao Keycloak (F2)."
  }

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).configs.params["server.insecure"] == true
    error_message = "O TLS termina no Envoy Gateway; o argocd-server serve HTTP interno."
  }
}

run "imagens_por_digest_e_cache_em_valkey" {
  command = plan

  assert {
    condition     = endswith(yamldecode(helm_release.argocd.values[0]).global.image.tag, "@sha256:f9e5538c04b2939ba54b4b880af4eeefd5cd8a87b4c64c8eb7bafb2e7fa057dc")
    error_message = "A imagem do Argo CD deve estar fixada por digest."
  }

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).redis.image.repository == "docker.io/valkey/valkey"
    error_message = "O cache do Argo CD usa Valkey (BSD), não Redis."
  }
}

run "saude_de_applications_habilitada" {
  command = plan

  assert {
    condition     = can(yamldecode(helm_release.argocd.values[0]).configs.cm["resource.customizations.health.argoproj.io_Application"])
    error_message = "Sem a customização de saúde, as sync waves do app-of-apps não esperam as apps filhas."
  }
}

run "app_raiz_recebe_perfil_e_revisao" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.root_app.values[0]).profile == "min"
    error_message = "A Application raiz deve receber o perfil."
  }

  assert {
    condition     = yamldecode(helm_release.root_app.values[0]).git.revision == "0123456789abcdef0123456789abcdef01234567"
    error_message = "A Application raiz deve sincronizar o commit informado."
  }
}

run "rejeita_perfil_invalido" {
  command = plan

  variables {
    profile = "medium"
  }

  expect_failures = [var.profile]
}

run "rejeita_repo_sem_https" {
  command = plan

  variables {
    git_repo_url = "git@github.com:example/lakehouse.git"
  }

  expect_failures = [var.git_repo_url]
}

run "hardening_da_review_f1" {
  command = plan

  variables {
    chart_repos            = ["https://charts.jetstack.io", "registry-1.docker.io/envoyproxy"]
    destination_namespaces = ["envoy-gateway-system"]
  }

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).global.networkPolicy.create == false
    error_message = "As NetworkPolicies do chart abrem o argocd-server a qualquer origem; o k8s-base e o platform-ingress cuidam disso."
  }

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).applicationSet.replicas == 0
    error_message = "ApplicationSets não são usados (ADR 0002)."
  }

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).redis.livenessProbe.enabled && yamldecode(helm_release.argocd.values[0]).controller.livenessProbe.enabled
    error_message = "Cache e controller precisam de livenessProbe."
  }

  assert {
    condition     = contains(yamldecode(helm_release.root_app.values[0]).project.sourceRepos, "https://github.com/example/lakehouse.git")
    error_message = "O AppProject aceita o repositório Git do projeto."
  }

  assert {
    condition     = length(yamldecode(helm_release.root_app.values[0]).project.sourceRepos) == 3
    error_message = "O AppProject aceita só o Git do projeto e os repositórios de chart do lock."
  }
}

run "chart_repos_sem_curinga" {
  command = plan

  variables {
    chart_repos = ["*"]
  }

  expect_failures = [var.chart_repos]
}

run "rbac_por_grupo_sem_acesso_padrao" {
  command = plan

  variables {
    local_admin_enabled = false
    oidc_group_roles    = { platform-admin = "role:admin", data-eng = "role:viewer" }
    gateway_egress      = { namespace = "envoy-gateway-system", port = 10443 }
  }

  assert {
    condition = (
      yamldecode(helm_release.argocd.values[0]).configs.rbac["policy.default"] == "" &&
      yamldecode(helm_release.argocd.values[0]).configs.rbac.scopes == "[groups]" &&
      strcontains(yamldecode(helm_release.argocd.values[0]).configs.rbac["policy.csv"], "g, platform-admin, role:admin") &&
      !strcontains(yamldecode(helm_release.argocd.values[0]).configs.rbac["policy.csv"], "logs")
    )
    error_message = "Grupos fora do mapa não podem ter acesso; platform-admin vira role:admin; o papel de leitura não vê logs."
  }

  assert {
    condition     = yamldecode(helm_release.argocd.values[0]).configs.cm["admin.enabled"] == false
    error_message = "Com SSO, o admin local fica desligado (SEG-02)."
  }

  assert {
    condition     = kubernetes_network_policy_v1.server_to_gateway[0].spec[0].egress[0].ports[0].port == "10443"
    error_message = "O argocd-server precisa sair para o proxy do Gateway (emissor OIDC)."
  }
}

run "rejeita_papel_desconhecido" {
  command = plan

  variables {
    oidc_group_roles = { analyst-vendas = "role:superuser" }
  }

  expect_failures = [var.oidc_group_roles]
}

run "ca_extra_no_trust_store_do_server" {
  command = plan

  variables {
    extra_ca_configmap = "lakehouse-dev-ca"
  }

  assert {
    condition = (
      yamldecode(helm_release.argocd.values[0]).server.env[0].value == "/etc/ssl/certs:/app/extra-ca" &&
      yamldecode(helm_release.argocd.values[0]).server.volumes[0].configMap.name == "lakehouse-dev-ca" &&
      yamldecode(helm_release.argocd.values[0]).server.volumes[0].configMap.optional == true
    )
    error_message = "O argocd-server confia na CA do ConfigMap via SSL_CERT_DIR, sem depender dele existir."
  }
}
