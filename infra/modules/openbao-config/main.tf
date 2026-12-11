# Configuração lógica do OpenBao (PRD, camada 3): KV v2, Kubernetes auth e uma policy por
# namespace consumidor. Cada SecretStore só lê os próprios caminhos: nada de ClusterSecretStore.

resource "vault_mount" "kv" {
  path        = var.kv_mount
  type        = "kv"
  options     = { version = "2" }
  description = "Segredos da plataforma lakehouse (materializados por External Secrets)."
}

resource "vault_auth_backend" "kubernetes" {
  type        = "kubernetes"
  path        = "kubernetes"
  description = "Pods se autenticam pelo ServiceAccount (SEG-03)."
}

# O OpenBao roda no cluster: usa o token e a CA do próprio pod para o TokenReview.
resource "vault_kubernetes_auth_backend_config" "this" {
  backend         = vault_auth_backend.kubernetes.path
  kubernetes_host = "https://kubernetes.default.svc:443"
}

resource "vault_policy" "consumer" {
  for_each = var.consumers

  name = "${each.key}-read"
  policy = join("\n", [for p in each.value : <<-HCL
    path "${var.kv_mount}/data/${p}" {
      capabilities = ["read"]
    }
  HCL
  ])
}

resource "vault_kubernetes_auth_backend_role" "consumer" {
  for_each = var.consumers

  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = each.key
  bound_service_account_names      = [var.service_account]
  bound_service_account_namespaces = [each.key]
  token_policies                   = [vault_policy.consumer[each.key].name]
  token_ttl                        = var.token_ttl
  token_max_ttl                    = var.token_ttl
  # Só tokens emitidos para o OpenBao (SecretStore: serviceAccountRef.audiences) (SEG-03).
  audience = var.audience

  depends_on = [vault_kubernetes_auth_backend_config.this]
}
