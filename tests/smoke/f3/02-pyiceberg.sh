#!/usr/bin/env bash
# F3 (aceite): PyIceberg cria, grava, lê e faz time travel numa tabela do Polaris, como o service
# account svc-smoke (writer em raw, bronze e silver; nunca em gold), lendo o storage só com
# credenciais temporárias do STS (ADR 0004, cenário 6) e só no prefixo da tabela.
# A imagem (tests/integration/pyiceberg) é montada aqui e publicada no registro local do Kind.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

ns=smoke-tests
pod=smoke-pyiceberg
src="$ROOT/tests/integration/pyiceberg"
registry="localhost:${REGISTRY_PORT:-5001}"
python_image="$(lock_image docker.io/library/python)"

command -v docker >/dev/null || fail "docker não encontrado"
command -v uv >/dev/null || fail "uv não encontrado (make tools)"
command -v trivy >/dev/null || fail "trivy não encontrado (make tools)"

# Monta sempre (o cache do Docker torna a remontagem barata), varre com o Trivy e usa o digest do
# push: o pod nunca roda uma tag que outro processo possa ter sobrescrito no registro local.
tag="$(cat "$src/Dockerfile" "$src/uv.lock" "$src/smoke_pyiceberg.py" <(printf '%s' "$python_image") | sha256sum | cut -c1-12)"
image="$registry/lakehouse/smoke-pyiceberg:$tag"
(cd "$src" && uv export --frozen --no-dev --no-emit-project --quiet -o requirements.txt)
docker build -q --build-arg "PYTHON_IMAGE=$python_image" -t "$image" "$src" >/dev/null || fail "build da imagem do smoke falhou"
rm -f "$src/requirements.txt"
# Supply chain (security.md): imagem própria bloqueia CRITICAL com correção disponível.
trivy_report="$(trivy image --quiet --exit-code 1 --severity CRITICAL --ignore-unfixed "$image" 2>&1)" || {
  printf '%s\n' "$trivy_report" >&2
  fail "trivy: vulnerabilidade CRITICAL corrigível na imagem do smoke"
}
docker push -q "$image" >/dev/null || fail "push para o registro local falhou"
digest="$(docker inspect --format '{{index .RepoDigests 0}}' "$image")"
case "$digest" in *@sha256:*) image="$digest" ;; *) fail "push sem digest: $digest" ;; esac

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
      env:
        - { name: TOKEN_URL, value: "$(token_url)" }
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
logs="$(k -n "$ns" logs "$pod" 2>&1 || true)"
# Evidências do aceite no log do pod: escopo da credencial, time travel e fim sem erro.
for mark in "credencial vendida restrita ao prefixo da tabela" "snapshots " "PYICEBERG-OK"; do
  if [ "$phase" != "Succeeded" ] || ! grep -q -F -e "$mark" <<<"$logs"; then
    k -n polaris logs deploy/polaris --tail=30 2>/dev/null | grep -e WARN -e ERROR | cut -c1-300 >&2 || true
    # Só o fim do traceback (a exceção) e as linhas de evidência já impressas.
    fail "smoke PyIceberg falhou (fase $phase, sem \"$mark\"): $(grep -e '^snapshots ' -e '^credencial ' <<<"$logs" || true) $(tail -n 3 <<<"$logs")"
  fi
done

echo "PyIceberg como svc-smoke: criar, gravar, ler e time travel ok; credencial vendida do STS só no prefixo da tabela ($(grep -e snapshots <<<"$logs"))"
