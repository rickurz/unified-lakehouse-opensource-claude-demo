output "namespaces" {
  description = "Nomes dos namespaces criados (use como dependência de quem instala neles)."
  value       = [for ns in kubernetes_namespace_v1.this : ns.metadata[0].name]
}
