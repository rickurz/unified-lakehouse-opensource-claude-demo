# Cluster Kind sem CNI padrão e sem kube-proxy: o Cilium assume os dois (stack bootstrap).
# Registro local no padrão da doc do kind 0.33 (local-registry), mas declarativo:
# o hosts.toml do containerd é montado nos nós em vez de copiado com docker exec.

locals {
  registry_name   = "kind-registry"
  registry_host   = "localhost:${var.registry_port}"
  certs_dir       = "${var.work_dir}/containerd-certs.d"
  kubeconfig_path = "${var.work_dir}/kubeconfig"

  # NodePorts fixos do Service do Envoy (ver gitops/charts/platform-ingress).
  http_node_port  = 30080
  https_node_port = 30443

  certs_mount = {
    host_path      = local.certs_dir
    container_path = "/etc/containerd/certs.d"
  }
}

resource "local_file" "registry_hosts" {
  filename             = "${local.certs_dir}/${local.registry_host}/hosts.toml"
  content              = "[host.\"http://${local.registry_name}:5000\"]\n"
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "kind_cluster" "this" {
  name            = var.name
  node_image      = var.node_image
  kubeconfig_path = local.kubeconfig_path
  # Sem CNI os nós só ficam Ready depois do Cilium; a espera é feita pelo make up.
  wait_for_ready = false

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    containerd_config_patches = [
      <<-TOML
      [plugins."io.containerd.grpc.v1.cri".registry]
        config_path = "/etc/containerd/certs.d"
      TOML
    ]

    networking {
      disable_default_cni = true
      kube_proxy_mode     = "none"
    }

    node {
      role = "control-plane"

      extra_port_mappings {
        container_port = local.http_node_port
        host_port      = var.http_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }

      extra_port_mappings {
        container_port = local.https_node_port
        host_port      = var.https_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }

      extra_mounts {
        host_path      = local.certs_mount.host_path
        container_path = local.certs_mount.container_path
        read_only      = true
      }
    }

    dynamic "node" {
      for_each = range(var.workers)
      content {
        role = "worker"

        extra_mounts {
          host_path      = local.certs_mount.host_path
          container_path = local.certs_mount.container_path
          read_only      = true
        }
      }
    }
  }

  depends_on = [local_file.registry_hosts]
}

resource "docker_image" "registry" {
  name         = var.registry_image
  keep_locally = true
}

# Criado depois do cluster porque usa a rede "kind", criada pelo kind.
resource "docker_container" "registry" {
  name    = local.registry_name
  image   = docker_image.registry.image_id
  restart = "always"

  ports {
    internal = 5000
    external = var.registry_port
    ip       = "127.0.0.1"
  }

  networks_advanced {
    name = "kind"
  }

  depends_on = [kind_cluster.this]
}

# Sub-rede da rede Docker "kind" (nós e registro): base das NetworkPolicies que liberam
# o kube-apiserver sem abrir 0.0.0.0/0.
data "docker_network" "kind" {
  name = "kind"

  depends_on = [kind_cluster.this]
}
