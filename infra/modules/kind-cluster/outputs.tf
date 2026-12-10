output "kubeconfig_path" {
  description = "Caminho do kubeconfig gerado para o cluster."
  value       = kind_cluster.this.kubeconfig_path
}

output "context_name" {
  description = "Nome do contexto do kubeconfig (kind-<name>)."
  value       = "kind-${var.name}"
}

output "api_server_host" {
  description = "Host do kube-apiserver visto de dentro da rede do Kind (usado pelo Cilium sem kube-proxy)."
  value       = "${var.name}-control-plane"
}

output "api_server_port" {
  description = "Porta do kube-apiserver dentro da rede do Kind."
  value       = 6443
}

output "registry_host" {
  description = "Endereço do registro local para push a partir do host (ex.: localhost:5001/imagem:tag)."
  value       = local.registry_host
}

output "node_count" {
  description = "Total de nós do cluster (control-plane + workers)."
  value       = 1 + var.workers
}

output "node_cidr" {
  description = "Sub-rede IPv4 da rede Docker do Kind (nós do cluster)."
  value       = one([for c in data.docker_network.kind.ipam_config : c.subnet if !strcontains(c.subnet, ":")])
}
