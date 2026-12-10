#!/usr/bin/env bash
# Funções comuns dos testes de smoke. Variáveis exportadas por scripts/cluster/smoke.sh.
set -euo pipefail

k() { kubectl --kubeconfig "$KUBECONFIG_FILE" --context "$KUBE_CONTEXT" "$@"; }
fail() { echo "FALHA: $*" >&2; exit 1; }

url_for() {
  if [ "$HTTPS_PORT" = "443" ]; then
    printf 'https://%s.%s' "$1" "$BASE_DOMAIN"
  else
    printf 'https://%s.%s:%s' "$1" "$BASE_DOMAIN" "$HTTPS_PORT"
  fi
}

# Imagem fixada no versions.lock.yaml (repo:tag@digest) de um componente.
lock_image() {
  local repo="$1"
  local line
  line="$(grep -E "repo: ${repo//./\\.}," "$ROOT/versions.lock.yaml" | head -n 1)"
  [ -n "$line" ] || fail "imagem $repo não está no versions.lock.yaml"
  local tag digest
  tag="$(printf '%s' "$line" | sed -E 's/.*tag: "?([^",]+)"?,.*/\1/')"
  digest="$(printf '%s' "$line" | sed -E 's/.*digest: "?(sha256:[a-f0-9]+)"?.*/\1/')"
  printf '%s:%s@%s' "$repo" "$tag" "$digest"
}

# Pod de teste compatível com PSS restricted, com wget/nslookup (busybox da imagem alpine do registry).
probe_pod() {
  local ns="$1" name="$2"
  local image
  image="$(lock_image docker.io/library/registry)"
  k -n "$ns" delete pod "$name" --ignore-not-found --wait=true >/dev/null
  k -n "$ns" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $name
  labels: { app.kubernetes.io/name: smoke-probe }
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    runAsGroup: 65534
    seccompProfile: { type: RuntimeDefault }
  containers:
    - name: probe
      image: $image
      command: ["sleep", "300"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
      resources:
        requests: { cpu: 10m, memory: 16Mi }
        limits: { memory: 32Mi }
EOF
  k -n "$ns" wait --for=condition=Ready "pod/$name" --timeout=120s >/dev/null
}
