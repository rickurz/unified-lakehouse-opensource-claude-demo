#!/usr/bin/env bash
# make smoke: roda os testes de integração em tests/smoke/<fase>/*.sh contra o Kind.
# Cada teste é um script que sai 0 (ok) ou != 0 (falha) e imprime o motivo.
set -uo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ -f "$KUBECONFIG_FILE" ] || die "kubeconfig não encontrado ($KUBECONFIG_FILE): rode make up primeiro."
export ROOT KUBECONFIG_FILE KUBE_CONTEXT BASE_DOMAIN HTTPS_PORT HTTP_PORT CA_FILE PROFILE

pass=0
fail=0
failed=()
for t in "$ROOT"/tests/smoke/*/*.sh; do
  [ -f "$t" ] || continue
  name="${t#"$ROOT/tests/smoke/"}"
  start=$(date +%s)
  if out="$(bash "$t" 2>&1)"; then
    pass=$((pass + 1))
    printf '  \033[32mok\033[0m    %-45s %3ss\n' "$name" "$(($(date +%s) - start))"
  else
    fail=$((fail + 1))
    failed+=("$name")
    printf '  \033[31mfalha\033[0m %-45s %3ss\n' "$name" "$(($(date +%s) - start))"
    printf '%s\n' "$out" | sed 's/^/        /'
  fi
done

log "smoke: $pass ok, $fail falha(s)"
[ "$fail" -eq 0 ] || die "smoke falhou: ${failed[*]}"
