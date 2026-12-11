# Storage de Dev (SeaweedFS): gera a chave estática do Polaris, guarda no OpenBao e publica a
# configuração de identidades do gateway S3. Os outputs (endpoint, region, bucket) são a mesma
# interface do módulo S3 de Prod (F9), para que values e Polaris não mudem por ambiente.
# Sem identidade anônima: o bucket recusa acesso sem assinatura (cenário 6).

resource "random_password" "access_key" {
  length  = 20
  upper   = true
  lower   = false
  numeric = true
  special = false
}

resource "random_password" "secret_key" {
  length  = 40
  special = false
}

locals {
  # Formato do -s3.config do SeaweedFS (identities). Ações só no bucket do lakehouse.
  s3_config = jsonencode({
    identities = [{
      name = var.identity
      credentials = [{
        accessKey = random_password.access_key.result
        secretKey = random_password.secret_key.result
      }]
      actions = [for a in ["Read", "Write", "List", "Tagging"] : "${a}:${var.bucket}"]
    }]
  })
}

# Lido pelo ExternalSecret do namespace seaweedfs (Secret seaweedfs-s3-config).
resource "vault_kv_secret_v2" "s3_config" {
  mount = var.kv_mount
  name  = "${var.namespace}/s3-config"
  data_json = jsonencode({
    seaweedfs_s3_config = local.s3_config
  })
}

# Chave do Polaris (F3 materializa no namespace polaris; o smoke da F2 usa no namespace seaweedfs).
resource "vault_kv_secret_v2" "identity" {
  mount = var.kv_mount
  name  = "${var.namespace}/s3-${var.identity}"
  data_json = jsonencode({
    AWS_ACCESS_KEY_ID     = random_password.access_key.result
    AWS_SECRET_ACCESS_KEY = random_password.secret_key.result
    AWS_REGION            = var.region
  })
}
