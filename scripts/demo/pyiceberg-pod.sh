#!/usr/bin/env bash
# Roda um script de tests/integration/pyiceberg num pod do namespace smoke-tests, como svc-smoke, e
# imprime o log. O storage não é publicado fora do cluster, por isso o PyIceberg roda num pod.
# Uso: pyiceberg-pod.sh <nome do pod> <script.py>. Sai != 0 se o pod não terminar com sucesso.
set -euo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../cluster/lib.sh"

pod="${1:?nome do pod}"
script="${2:?script}"
ns=smoke-tests
[ -f "$ROOT/tests/integration/pyiceberg/$script" ] || die "script inexistente: $script"
image="$("$ROOT/scripts/images/build.sh" smoke-pyiceberg)"

cleanup() { k -n "$ns" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT
k -n "$ns" delete pod "$pod" --ignore-not-found --wait=true >/dev/null

k -n "$ns" apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $pod
  labels: { app.kubernetes.io/name: smoke-pyiceberg }
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  enableServiceLinks: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    runAsGroup: 65534
    seccompProfile: { type: RuntimeDefault }
  containers:
    - name: pyiceberg
      image: $image
      command: ["python", "-I", "-B", "/app/$script"]
      env:
        - { name: TOKEN_URL, value: "$(service_url keycloak)/realms/lakehouse/protocol/openid-connect/token" }
        - { name: POLARIS_URI, value: "http://polaris.polaris.svc.cluster.local:8181/api/catalog" }
        - { name: WAREHOUSE, value: lakehouse }
        - { name: CA_FILE, value: /ca/ca.crt }
        - { name: HOME, value: /tmp }
        - name: CLIENT_ID
          valueFrom: { secretKeyRef: { name: smoke-svc-smoke, key: clientId } }
        - name: CLIENT_SECRET
          valueFrom: { secretKeyRef: { name: smoke-svc-smoke, key: clientSecret } }
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
      resources:
        requests: { cpu: 100m, memory: 256Mi }
        limits: { cpu: "1", memory: 768Mi }
      volumeMounts:
        - { name: ca, mountPath: /ca, readOnly: true }
        - { name: tmp, mountPath: /tmp }
  volumes:
    - name: ca
      secret:
        secretName: lakehouse-dev-ca-bundle
        items: [{ key: ca.crt, path: ca.crt }]
    - name: tmp
      emptyDir: { sizeLimit: 64Mi }
YAML

phase=""
for _ in $(seq 1 60); do
  phase="$(k -n "$ns" get pod "$pod" -o jsonpath='{.status.phase}')"
  case "$phase" in Succeeded | Failed) break ;; esac
  sleep 3
done
k -n "$ns" logs "$pod" 2>&1 || true
[ "$phase" = "Succeeded" ] || die "pod $pod terminou em ${phase:-timeout}"
