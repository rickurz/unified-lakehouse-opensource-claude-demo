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
