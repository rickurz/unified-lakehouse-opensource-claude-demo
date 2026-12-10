#!/usr/bin/env bash
# F1 / SEG-14: default-deny entre namespaces, com DNS liberado (positivo e negativo).
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

ns=cert-manager
pod=smoke-netpol-probe
open_ns=smoke-open-egress
cleanup() {
  k -n "$ns" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  k delete ns "$open_ns" --ignore-not-found --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT

for n in argocd cert-manager envoy-gateway-system; do
  k -n "$n" get networkpolicy default-deny >/dev/null 2>&1 || fail "namespace $n sem NetworkPolicy default-deny"
done

probe_pod "$ns" "$pod"

# Positivo: DNS resolve (liberação explícita para o kube-dns).
k -n "$ns" exec "$pod" -- nslookup argocd-server.argocd.svc.cluster.local >/dev/null 2>&1 ||
  fail "DNS não resolve a partir de $ns (a liberação de DNS deveria permitir)"

# Negativo: cert-manager não tem liberação para o argocd-server; a conexão deve falhar.
if k -n "$ns" exec "$pod" -- wget -q -T 5 -O /dev/null http://argocd-server.argocd.svc.cluster.local/healthz 2>/dev/null; then
  fail "tráfego $ns -> argocd-server foi permitido; o default-deny deveria bloquear"
fi

# Negativo: saída para a internet bloqueada (cert-manager não tem liberação de egress externo).
if k -n "$ns" exec "$pod" -- wget -q -T 5 -O /dev/null https://github.com 2>/dev/null; then
  fail "saída de $ns para a internet foi permitida"
fi

# Negativo de ingress: mesmo com egress totalmente liberado na origem, o argocd-server só
# aceita o proxy do Gateway (prova que nenhuma política do chart abre o ingress).
k apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $open_ns
  labels:
    pod-security.kubernetes.io/enforce: restricted
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-all-egress
  namespace: $open_ns
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress: [{}]
EOF
probe_pod "$open_ns" "$pod"
k -n "$open_ns" exec "$pod" -- nslookup argocd-server.argocd.svc.cluster.local >/dev/null 2>&1 ||
  fail "DNS não resolve a partir de $open_ns"
if k -n "$open_ns" exec "$pod" -- wget -q -T 5 -O /dev/null http://argocd-server.argocd.svc.cluster.local/healthz 2>/dev/null; then
  fail "argocd-server aceitou tráfego de $open_ns; só o proxy do Gateway deveria entrar"
fi

echo "default-deny ativo; ingress do argocd-server restrito ao Gateway; DNS liberado; $ns -> argocd e $ns -> internet bloqueados"
