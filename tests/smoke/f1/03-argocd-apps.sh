#!/usr/bin/env bash
# F1 (aceite): todas as Applications Synced/Healthy e o perfil decide quais existem.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

apps="$(k -n argocd get applications.argoproj.io -o jsonpath='{range .items[*]}{.metadata.name} {.status.sync.status} {.status.health.status}{"\n"}{end}')"
bad="$(printf '%s\n' "$apps" | awk 'NF && !($2 == "Synced" && $3 == "Healthy")')"
[ -z "$bad" ] || fail "Applications fora de Synced/Healthy: $bad"

for app in lakehouse-root envoy-gateway platform-ingress; do
  grep -q "^$app " <<<"$apps" || fail "Application $app não existe"
done

# O Gateway foi aceito e programado pelo Envoy Gateway.
programmed="$(k -n envoy-gateway-system get gateway lakehouse -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}')"
[ "$programmed" = "True" ] || fail "Gateway lakehouse não está Programmed"

echo "$(printf '%s\n' "$apps" | awk 'NF' | wc -l | tr -d ' ') Applications Synced/Healthy; Gateway Programmed"
