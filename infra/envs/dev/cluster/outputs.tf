output "kubeconfig_path" {
  description = "Caminho do kubeconfig do cluster Kind."
  value       = module.kind_cluster.kubeconfig_path
}

output "context_name" {
  description = "Contexto do kubeconfig."
  value       = module.kind_cluster.context_name
}

output "api_server_host" {
  description = "Host do kube-apiserver dentro da rede do Kind (entrada da stack bootstrap)."
  value       = module.kind_cluster.api_server_host
}

output "node_count" {
  description = "Total de nós do cluster."
  value       = module.kind_cluster.node_count
}

output "registry_host" {
  description = "Registro local acessível do host."
  value       = module.kind_cluster.registry_host
}

output "node_cidr" {
  description = "Sub-rede IPv4 dos nós; a stack bootstrap a usa nas NetworkPolicies do apiserver."
  value       = module.kind_cluster.node_cidr
}
