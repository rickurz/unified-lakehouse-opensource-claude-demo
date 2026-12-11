#!/usr/bin/env bash
# F2 (aceite): upload e download no bucket lakehouse-dev a partir de um pod de teste, com a chave
# do Polaris (assinatura SigV4); acesso anônimo recusado (cenário 6); versionamento ligado.
# A chave só existe durante o teste: um ExternalSecret efêmero a materializa e é apagado no fim
# (o Secret vai junto, creationPolicy Owner). No pod ela chega por env e vai para um netrc em
# /tmp, nunca para a linha de comando nem para o log.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

ns=seaweedfs
pod=smoke-bucket
es=smoke-s3-polaris
host=seaweedfs-all-in-one.seaweedfs.svc.cluster.local
image="$(lock_image docker.io/curlimages/curl)"

cleanup() {
  k -n "$ns" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  k -n "$ns" delete externalsecret "$es" --ignore-not-found --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT

k -n "$ns" delete pod "$pod" --ignore-not-found --wait=true >/dev/null
k -n "$ns" apply -f - >/dev/null <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: $es
spec:
  refreshInterval: 1h
  secretStoreRef: { kind: SecretStore, name: openbao }
  target: { name: $es, creationPolicy: Owner, deletionPolicy: Delete }
  dataFrom:
    - extract: { key: seaweedfs/s3-polaris }
EOF
k -n "$ns" wait externalsecret "$es" --for=condition=Ready --timeout=90s >/dev/null ||
  fail "ExternalSecret efêmero com a chave do Polaris não ficou Ready"

k -n "$ns" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $pod
  labels: { app.kubernetes.io/name: smoke-bucket }
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 100
    runAsGroup: 101
    seccompProfile: { type: RuntimeDefault }
  containers:
    - name: s3
      image: $image
      envFrom:
        - secretRef: { name: $es }
      env:
        - { name: S3_HOST, value: "$host" }
        - { name: ENDPOINT, value: "http://$host:8333" }
        - { name: BUCKET, value: lakehouse-dev }
      command: ["/bin/sh", "-c"]
      args:
        - |
          set -eu
          umask 077
          printf 'machine %s login %s password %s\n' "\$S3_HOST" "\$AWS_ACCESS_KEY_ID" "\$AWS_SECRET_ACCESS_KEY" > /tmp/netrc
          unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
          s3() { curl -sS --netrc-file /tmp/netrc --aws-sigv4 "aws:amz:\${AWS_REGION}:s3" "\$@"; }
          obj="\$ENDPOINT/\$BUCKET/_smoke/f2-\$(date +%s).txt"
          body="lakehouse f2 \$(date +%s)"
          printf '%s' "\$body" > /tmp/up.txt
          code=\$(s3 -o /dev/null -w '%{http_code}' -T /tmp/up.txt "\$obj")
          [ "\$code" = "200" ] || { echo "PUT assinado: \$code"; exit 1; }
          got=\$(s3 --fail "\$obj")
          [ "\$got" = "\$body" ] || { echo "GET devolveu conteúdo diferente"; exit 1; }
          anon_get=\$(curl -sS -o /dev/null -w '%{http_code}' "\$obj")
          [ "\$anon_get" = "403" ] || { echo "GET anônimo deveria dar 403, deu \$anon_get"; exit 1; }
          anon_put=\$(curl -sS -o /dev/null -w '%{http_code}' -T /tmp/up.txt "\$ENDPOINT/\$BUCKET/_smoke/anon.txt")
          [ "\$anon_put" = "403" ] || { echo "PUT anônimo deveria dar 403, deu \$anon_put"; exit 1; }
          versioning=\$(s3 --fail "\$ENDPOINT/\$BUCKET?versioning")
          echo "\$versioning" | grep -q "<Status>Enabled</Status>" || { echo "versionamento não está ligado"; exit 1; }
          s3 --fail -o /dev/null -X DELETE "\$obj"
          echo "S3-OK"
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
      volumeMounts:
        - { name: tmp, mountPath: /tmp }
      resources:
        requests: { cpu: 10m, memory: 16Mi }
        limits: { cpu: 200m, memory: 64Mi }
  volumes:
    - name: tmp
      emptyDir: { sizeLimit: 1Mi }
EOF

phase=""
for _ in $(seq 1 40); do
  phase="$(k -n "$ns" get pod "$pod" -o jsonpath='{.status.phase}')"
  case "$phase" in Succeeded | Failed) break ;; esac
  sleep 3
done
logs="$(k -n "$ns" logs "$pod" 2>&1 || true)"
if [ "$phase" != "Succeeded" ] || ! grep -q -e "S3-OK" <<<"$logs"; then
  fail "teste S3 falhou (fase $phase): $logs"
fi

echo "PUT/GET assinados no lakehouse-dev ok; anônimo recebe 403; versionamento Enabled; chave efêmera removida"
