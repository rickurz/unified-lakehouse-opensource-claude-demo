mock_provider "random" {}
mock_provider "vault" {}

variables {
  kv_mount = "lakehouse"
}

run "interface_igual_a_do_s3_de_prod" {
  command = plan

  assert {
    condition     = output.endpoint == "http://seaweedfs-all-in-one.seaweedfs.svc.cluster.local:8333"
    error_message = "O endpoint deve apontar para o gateway S3 interno do SeaweedFS."
  }

  assert {
    condition     = output.bucket == "lakehouse-dev" && output.region == "us-east-1"
    error_message = "bucket e region compõem a interface comum com o S3 de Prod."
  }
}

run "so_o_polaris_tem_chave_e_so_no_bucket" {
  command = plan

  assert {
    condition     = length(jsondecode(jsondecode(vault_kv_secret_v2.s3_config.data_json).seaweedfs_s3_config).identities) == 1
    error_message = "Só uma identidade com chave estática (Polaris); nenhuma anônima (cenário 6)."
  }

  assert {
    condition = alltrue([
      for a in jsondecode(jsondecode(vault_kv_secret_v2.s3_config.data_json).seaweedfs_s3_config).identities[0].actions :
      endswith(a, ":lakehouse-dev")
    ])
    error_message = "As ações da identidade ficam restritas ao bucket do lakehouse (nada de Admin)."
  }

  assert {
    condition     = vault_kv_secret_v2.identity.name == "seaweedfs/s3-polaris"
    error_message = "A chave do Polaris fica em seaweedfs/s3-polaris no OpenBao."
  }
}

run "rejeita_bucket_invalido" {
  command = plan

  variables {
    bucket = "Lakehouse_Dev"
  }

  expect_failures = [var.bucket]
}

run "sts_so_o_polaris_assume_e_so_no_prefixo" {
  command = plan

  assert {
    condition     = output.sts_role_arn == "arn:aws:iam::000000000000:role/polaris-catalog-lakehouse"
    error_message = "A role do catálogo segue o nome da role IAM de Prod (polaris-catalog-<catalogo>)."
  }

  assert {
    condition = (
      jsondecode(jsondecode(vault_kv_secret_v2.iam_config.data_json).iam_json).roles[0].trustPolicy.Statement[0].Principal.AWS ==
      "arn:aws:iam::000000000000:user/polaris"
    )
    error_message = "Só a identidade do Polaris pode assumir a role (cenário 6)."
  }

  assert {
    condition     = jsondecode(jsondecode(vault_kv_secret_v2.iam_config.data_json).iam_json).policy.defaultEffect == "Deny"
    error_message = "O IAM do SeaweedFS nega por padrão."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(jsondecode(vault_kv_secret_v2.iam_config.data_json).iam_json).policies[0].document.Statement : [
        for r in s.Resource : startswith(r, "arn:aws:s3:::lakehouse-dev")
      ]
    ]))
    error_message = "A policy da role só alcança o bucket do lakehouse."
  }

  assert {
    condition = (
      jsondecode(jsondecode(vault_kv_secret_v2.iam_config.data_json).iam_json).policies[0].document.Statement[0].Resource[0] ==
      "arn:aws:s3:::lakehouse-dev/lakehouse/*"
    )
    error_message = "Leitura e escrita só no prefixo do catálogo."
  }

  assert {
    condition     = jsondecode(jsondecode(vault_kv_secret_v2.iam_config.data_json).iam_json).roles[0].maxSessionDuration <= 3600
    error_message = "Credenciais temporárias com TTL ≤ 1 h."
  }
}

run "rejeita_ttl_acima_de_uma_hora" {
  command = plan

  variables {
    session_duration = 7200
  }

  expect_failures = [var.session_duration]
}
