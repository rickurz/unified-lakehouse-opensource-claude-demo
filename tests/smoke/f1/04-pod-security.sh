#!/usr/bin/env bash
# F1 / SEG-13: namespaces da plataforma aplicam PSS restricted (positivo e negativo).
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

for ns in argocd cert-manager envoy-gateway-system; do
  level="$(k get ns "$ns" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')"
  [ "$level" = "restricted" ] || fail "namespace $ns sem PSS restricted (enforce=$level)"
done

image="$(lock_image docker.io/library/registry)"

# Negativo: pod privilegiado é rejeitado pela admissão (dry-run no servidor passa pelo PSA).
if out="$(k -n argocd run pss-privileged --image="$image" --restart=Never --dry-run=server \
  --overrides='{"spec":{"containers":[{"name":"pss-privileged","image":"'"$image"'","securityContext":{"privileged":true}}]}}' 2>&1)"; then
  fail "pod privilegiado foi aceito em argocd: $out"
fi
grep -q 'violates PodSecurity' <<<"$out" || fail "rejeição inesperada (não veio do PSA): $out"

# Positivo: pod compatível com restricted é aceito.
k -n argocd run pss-restricted --image="$image" --restart=Never --dry-run=server --overrides='{
  "spec": {
    "securityContext": {"runAsNonRoot": true, "runAsUser": 65534, "seccompProfile": {"type": "RuntimeDefault"}},
    "containers": [{"name": "pss-restricted", "image": "'"$image"'",
      "securityContext": {"allowPrivilegeEscalation": false, "capabilities": {"drop": ["ALL"]}}}]
  }}' >/dev/null || fail "pod restricted foi rejeitado"

echo "PSS restricted aplicado; pod privilegiado rejeitado, pod restricted aceito"
