# Testes de unidade sem Docker: providers simulados, só plan.
mock_provider "kind" {}
mock_provider "docker" {
  mock_data "docker_network" {
    defaults = {
      ipam_config = [
        { subnet = "172.18.0.0/16", gateway = "172.18.0.1", ip_range = "", aux_address = {} },
        { subnet = "fc00:f853:ccd:e793::/64", gateway = "", ip_range = "", aux_address = {} },
      ]
    }
  }
}
mock_provider "local" {}

variables {
  workers        = 2
  node_image     = "docker.io/kindest/node:v1.35.8@sha256:07b2536e30b803ed61d1677a79df6115f798ce64c80f9e22f6ed45afd09323c0"
  registry_image = "docker.io/library/registry:3.1.4@sha256:d7dbad838027a9f30bac9bf39cb9be62e47b2a90173fd103e81235bc63861309"
  work_dir       = "/tmp/lakehouse-test"
}

run "perfil_min_tem_control_plane_e_2_workers" {
  command = plan

  assert {
    condition     = length(kind_cluster.this.kind_config[0].node) == 3
    error_message = "O perfil min deve ter 1 control-plane e 2 workers."
  }

  assert {
    condition     = length([for n in kind_cluster.this.kind_config[0].node : n if n.role == "worker"]) == 2
    error_message = "Devem existir exatamente 2 workers."
  }
}

run "perfil_full_tem_3_workers" {
  command = plan

  variables {
    workers = 3
  }

  assert {
    condition     = length([for n in kind_cluster.this.kind_config[0].node : n if n.role == "worker"]) == 3
    error_message = "O perfil full deve ter 3 workers."
  }
}

run "cni_e_kube_proxy_desligados_para_o_cilium" {
  command = plan

  assert {
    condition     = kind_cluster.this.kind_config[0].networking[0].disable_default_cni == true
    error_message = "O CNI padrão do Kind precisa estar desligado (o Cilium é o CNI)."
  }

  assert {
    condition     = kind_cluster.this.kind_config[0].networking[0].kube_proxy_mode == "none"
    error_message = "O kube-proxy precisa estar desligado (o Cilium o substitui)."
  }
}

run "portas_so_em_localhost" {
  command = plan

  assert {
    condition = alltrue([
      for m in kind_cluster.this.kind_config[0].node[0].extra_port_mappings : m.listen_address == "127.0.0.1"
    ])
    error_message = "As portas mapeadas no host devem escutar só em 127.0.0.1."
  }

  assert {
    condition     = one(docker_container.registry.ports).ip == "127.0.0.1"
    error_message = "O registro local deve escutar só em 127.0.0.1."
  }
}

run "todos_os_nos_montam_a_config_do_registro" {
  command = plan

  assert {
    condition = alltrue([
      for n in kind_cluster.this.kind_config[0].node : length(n.extra_mounts) == 1
    ])
    error_message = "Todos os nós precisam montar /etc/containerd/certs.d."
  }

  assert {
    condition     = output.context_name == "kind-lakehouse"
    error_message = "O contexto esperado é kind-lakehouse (usado pelos hooks e pelo Makefile)."
  }
}

run "rejeita_imagem_sem_digest" {
  command = plan

  variables {
    node_image = "docker.io/kindest/node:v1.35.8"
  }

  expect_failures = [var.node_image]
}

run "rejeita_quantidade_de_workers_invalida" {
  command = plan

  variables {
    workers = 0
  }

  expect_failures = [var.workers]
}

run "node_cidr_ipv4_da_rede_kind" {
  command = apply

  assert {
    condition     = output.node_cidr == "172.18.0.0/16"
    error_message = "node_cidr é a sub-rede IPv4 da rede Docker do Kind (ignora a IPv6)."
  }
}
