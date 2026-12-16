# Storage de Dev (SeaweedFS): gera a chave estática do Polaris, guarda no OpenBao e publica a
# configuração de identidades e de STS do gateway S3. Os outputs (endpoint, region, bucket,
# sts_role_arn) são a mesma interface do módulo S3 de Prod (F9), para que values e Polaris não
# mudem por ambiente. Sem identidade anônima: o bucket recusa acesso sem assinatura (cenário 6).
#
# Credential vending (ADR 0004): o Polaris chama AssumeRole no STS do próprio gateway S3, com a
# chave estática, na role do catálogo, e manda uma session policy com o prefixo da tabela. As
# engines recebem só essas credenciais temporárias (TTL ≤ 1 h), nunca a chave estática.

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

# Chave HMAC que assina os tokens de sessão do STS (32 bytes, base64).
resource "random_bytes" "sts_signing_key" {
  length = 32
}

locals {
  account_id   = "000000000000" # conta padrão do STS do SeaweedFS
  identity_arn = "arn:aws:iam::${local.account_id}:user/${var.identity}"
  role_arn     = "arn:aws:iam::${local.account_id}:role/${var.catalog_role}"
  prefix       = trim(var.catalog_prefix, "/")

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

  # Formato do -s3.iam.config (IAM avançado + STS). Nega por padrão; a única role só pode ser
  # assumida pela identidade do Polaris e só alcança o prefixo do catálogo no bucket.
  iam_config = jsonencode({
    sts = {
      tokenDuration    = "${var.session_duration}s"
      maxSessionLength = "${var.session_duration}s"
      issuer           = "seaweedfs-sts"
      signingKey       = random_bytes.sts_signing_key.base64
      accountId        = local.account_id
    }
    policy = { defaultEffect = "Deny" }
    roles = [{
      roleName           = var.catalog_role
      roleArn            = local.role_arn
      description        = "Role do catálogo ${local.prefix}: assumida só pelo Polaris (credential vending)."
      maxSessionDuration = var.session_duration
      attachedPolicies   = [var.catalog_role]
      trustPolicy = {
        Version = "2012-10-17"
        Statement = [{
          Effect    = "Allow"
          Principal = { AWS = local.identity_arn }
          Action    = ["sts:AssumeRole"]
        }]
      }
    }]
    policies = [{
      name = var.catalog_role
      document = {
        Version = "2012-10-17"
        Statement = [
          {
            Effect   = "Allow"
            Action   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:DeleteObject"]
            Resource = ["arn:aws:s3:::${var.bucket}/${local.prefix}/*"]
          },
          {
            Effect    = "Allow"
            Action    = ["s3:ListBucket"]
            Resource  = ["arn:aws:s3:::${var.bucket}"]
            Condition = { StringLike = { "s3:prefix" = ["${local.prefix}/*"] } }
          },
          {
            Effect   = "Allow"
            Action   = ["s3:GetBucketLocation"]
            Resource = ["arn:aws:s3:::${var.bucket}"]
          },
        ]
      }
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

# Lido pelo ExternalSecret do namespace seaweedfs (Secret seaweedfs-iam-config, -s3.iam.config).
resource "vault_kv_secret_v2" "iam_config" {
  mount = var.kv_mount
  name  = "${var.namespace}/iam-config"
  data_json = jsonencode({
    iam_json = local.iam_config
  })
}

# Chave do Polaris: materializada só no namespace polaris (o smoke da F2 usa uma cópia efêmera).
resource "vault_kv_secret_v2" "identity" {
  mount = var.kv_mount
  name  = "${var.namespace}/s3-${var.identity}"
  data_json = jsonencode({
    AWS_ACCESS_KEY_ID     = random_password.access_key.result
    AWS_SECRET_ACCESS_KEY = random_password.secret_key.result
    AWS_REGION            = var.region
  })
}
