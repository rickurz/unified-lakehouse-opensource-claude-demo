#!/usr/bin/env bash
# F2 (SEG-11): segredos só vêm do OpenBao via External Secrets, um SecretStore por namespace.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

namespaces="argocd keycloak postgres seaweedfs"

# Nada de ClusterSecretStore: daria a um namespace acesso a segredos de outro.
cluster_stores="$(k get clustersecretstores.external-secrets.io -o name 2>/dev/null || true)"
[ -z "$cluster_stores" ] || fail "não deveria existir ClusterSecretStore: $cluster_stores"

for ns in $namespaces; do
  ready="$(k -n "$ns" get secretstore openbao -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
  [ "$ready" = "True" ] || fail "SecretStore openbao em $ns não está Ready ($ready)"

  # name status, um por linha
  status="$(k -n "$ns" get externalsecrets.external-secrets.io \
    -o jsonpath='{range .items[*]}{.metadata.name} {.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}')"
  [ -n "$status" ] || fail "nenhum ExternalSecret em $ns"
  bad="$(printf '%s\n' "$status" | awk 'NF && $2 != "True"')"
  [ -z "$bad" ] || fail "ExternalSecrets fora de Ready em $ns: $bad"
done

# Isolamento: o role de um namespace não lê o caminho de outro. O SecretStore do seaweedfs
# tenta ler a senha do admin do Keycloak e precisa ser negado pelo OpenBao.
k -n seaweedfs delete externalsecret smoke-cross-ns --ignore-not-found --wait=true >/dev/null
k -n seaweedfs apply -f - >/dev/null <<'EOF'
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: smoke-cross-ns
spec:
  refreshInterval: 1h
  secretStoreRef: { kind: SecretStore, name: openbao }
  target: { name: smoke-cross-ns, creationPolicy: Owner }
  data:
    - secretKey: password
      remoteRef: { key: keycloak/admin, property: password }
EOF
reason=""
for _ in $(seq 1 20); do
  reason="$(k -n seaweedfs get externalsecret smoke-cross-ns -o jsonpath='{.status.conditions[?(@.type=="Ready")].reason}' 2>/dev/null || true)"
  [ -n "$reason" ] && break
  sleep 3
done
created="$(k -n seaweedfs get secret smoke-cross-ns -o name 2>/dev/null || true)"
k -n seaweedfs delete externalsecret smoke-cross-ns --ignore-not-found --wait=false >/dev/null
[ -z "$created" ] || fail "o namespace seaweedfs leu um segredo do keycloak (policy aberta demais)"
[ "$reason" = "SecretSyncedError" ] || fail "esperava SecretSyncedError (permissão negada), recebi '$reason'"

echo "SecretStores Ready em: $namespaces; ExternalSecrets sincronizados; leitura entre namespaces negada"
