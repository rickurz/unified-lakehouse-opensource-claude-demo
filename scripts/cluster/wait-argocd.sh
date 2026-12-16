#!/usr/bin/env bash
# Espera as Applications do Argo CD ficarem Synced e Healthy (ou falha com o diagnóstico).
# Uso: wait-argocd.sh [app...]   sem argumentos, espera todas.
set -euo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

timeout="${ARGOCD_WAIT_TIMEOUT:-900}"
deadline=$(($(date +%s) + timeout))

wanted="$*"
log "aguardando Applications do Argo CD Synced/Healthy (${wanted:-todas}; até ${timeout}s)"
while :; do
  # nome sync health, uma por linha
  status="$(k -n argocd get applications.argoproj.io \
    -o jsonpath='{range .items[*]}{.metadata.name} {.status.sync.status} {.status.health.status}{"\n"}{end}' 2>/dev/null || true)"

  if [ -n "$wanted" ]; then
    # Só as pedidas; a que ainda não existe conta como pendente.
    status="$(for app in $wanted; do
      grep -e "^$app " <<<"$status" || echo "$app Ausente Ausente"
    done)"
  fi

  if [ -n "$status" ]; then
    pending="$(printf '%s\n' "$status" | awk 'NF && !($2 == "Synced" && $3 == "Healthy")')"
    total="$(printf '%s\n' "$status" | awk 'NF' | wc -l | tr -d ' ')"
    # Raiz + apps filhas: com menos de 2 o app-of-apps ainda não gerou as filhas.
    if [ -z "$pending" ] && { [ -n "$wanted" ] || [ "$total" -ge 2 ]; }; then
      printf '%s\n' "$status" | awk 'NF {printf "  %-20s %-8s %s\n", $1, $2, $3}'
      log "$total Applications Synced/Healthy"
      exit 0
    fi
  fi

  if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "Applications fora do estado esperado:" >&2
    printf '%s\n' "${pending:-$status}" >&2
    for app in $(printf '%s\n' "${pending:-}" | awk 'NF {print $1}'); do
      echo "--- $app" >&2
      k -n argocd get applications.argoproj.io "$app" \
        -o jsonpath='{.status.conditions}{"\n"}{.status.operationState.message}{"\n"}' >&2 || true
    done
    k get pods -A --field-selector=status.phase!=Running,status.phase!=Succeeded >&2 || true
    die "timeout esperando o Argo CD"
  fi
  sleep 10
done
