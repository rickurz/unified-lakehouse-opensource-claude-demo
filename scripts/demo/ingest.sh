#!/usr/bin/env bash
# Job Spark de ingestão (cenário 1): monta a imagem, cria o SparkApplication e espera o fim.
# Imprime a linha INGESTAO-OK do driver. Com --reset, apaga as tabelas antes (make reset-data).
set -euo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../cluster/lib.sh"

args=()
case "${1:-}" in
  '') ;;
  --reset) args=(--set 'job.args={--reset}') ;;
  *) die "uso: ingest.sh [--reset]" ;;
esac
[ -s "$KUBECONFIG_FILE" ] || die "cluster não encontrado: rode 'make up' antes."
command -v helm >/dev/null || die "helm não encontrado (make tools)"

ns=spark
app=ingestao-vendas
image="$("$ROOT/scripts/images/build.sh" spark)"

# O SparkApplication é dono dos pods: apagar a execução anterior leva junto driver e executors.
k -n "$ns" delete sparkapplications.spark.apache.org "$app" --ignore-not-found --wait=true --timeout=120s >/dev/null
k -n "$ns" wait --for=delete pod -l "spark.operator/spark-app-name=$app" --timeout=120s >/dev/null 2>&1 || true

helm template spark-jobs "$ROOT/gitops/charts/spark-jobs" -n "$ns" \
  --set components.network=false,components.job=true --set "job.name=$app" --set "job.image=$image" \
  --set "job.catalog.tokenUrl=$(service_url keycloak)/realms/lakehouse/protocol/openid-connect/token" \
  --set job.trustStore.secret=lakehouse-dev-ca-bundle "${args[@]}" | k apply -f - >/dev/null

driver() {
  k -n "$ns" get pods -l "spark.operator/spark-app-name=$app,spark-role=driver" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null
}
diagnose() {
  echo "--- estado do SparkApplication" >&2
  k -n "$ns" get sparkapplications.spark.apache.org "$app" -o jsonpath='{.status}' >&2 || true
  echo >&2
  k -n "$ns" get pods,events >&2 || true
  k -n spark-operator logs deploy/spark-kubernetes-operator --tail=20 >&2 || true
  local pod
  pod="$(driver || true)"
  # O Spark esconde credenciais no log (spark.redaction.regex).
  if [ -n "$pod" ]; then
    k -n "$ns" logs "$pod" --tail=20 >&2 || true
    echo "--- exceções do driver (sem a pilha)" >&2
    k -n "$ns" logs "$pod" | grep -E -e '(Exception|Error)(:|$)|^Caused by' | cut -c1-400 | tail -n 15 >&2 || true
  fi
}

status=""
for _ in $(seq 1 120); do
  status="$(k -n "$ns" get sparkapplications.spark.apache.org "$app" -o jsonpath='{.status}' 2>/dev/null || true)"
  if grep -q -F -e '"currentStateSummary":"Succeeded"' <<<"$status"; then
    pod="$(driver || true)"
    result="$(k -n "$ns" logs "$pod" | grep -e '^INGESTAO-OK ' || true)"
    [ -n "$result" ] || { diagnose; die "o driver terminou sem INGESTAO-OK"; }
    printf '%s\n' "$result"
    exit 0
  fi
  if grep -q -E -e '"currentStateSummary":"(Failed|SchedulingFailure|DriverEvicted|[A-Za-z]*TimedOut)"' <<<"$status"; then
    break
  fi
  sleep 5
done
diagnose
die "o job de ingestão não terminou com sucesso"
