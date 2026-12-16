#!/usr/bin/env bash
# make demo: roda os cenários já implementados do perfil ativo, em ordem, e imprime o resultado e o
# tempo de cada um. Um só cenário: scripts/demo/run.sh 2
set -uo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../cluster/lib.sh"

PROFILE="${PROFILE:-min}"
only="${1:-}"
[ -s "$KUBECONFIG_FILE" ] || die "cluster não encontrado: rode 'make up' antes."
command -v uv >/dev/null || die "uv não encontrado (make tools)"
# Cenários 1 a 7 no perfil min; 8 a 11 só no full (docs/PRD.md).
last=7
[ "$PROFILE" = "full" ] && last=11
export KUBE_CONTEXT BASE_DOMAIN HTTPS_PORT PROFILE

pass=0
failed=()
for dir in "$ROOT"/demo/scenarios/[0-9][0-9]-*/; do
  name="$(basename "$dir")"
  number=$((10#${name%%-*}))
  [ "$number" -le "$last" ] || continue
  [ -z "$only" ] || [ "$number" = "$only" ] || continue
  start=$(date +%s)
  if out="$(cd "$ROOT/demo" && uv run --quiet --frozen pytest -q --tb=short --no-header -p no:cacheprovider "scenarios/$name" 2>&1)"; then
    pass=$((pass + 1))
    printf '  \033[32mok\033[0m    cenário %2d  %-34s %4ss\n' "$number" "${name#*-}" "$(($(date +%s) - start))"
  else
    failed+=("$number")
    printf '  \033[31mfalha\033[0m cenário %2d  %-34s %4ss\n' "$number" "${name#*-}" "$(($(date +%s) - start))"
    printf '%s\n' "$out" | tail -n 120 | sed 's/^/        /'
  fi
done

[ $((pass + ${#failed[@]})) -gt 0 ] || die "nenhum cenário ${only:-implementado} no perfil $PROFILE"
log "demo (perfil $PROFILE): $pass ok, ${#failed[@]} falha(s); o perfil tem $last cenários, os demais chegam nas próximas fases"
[ "${#failed[@]}" -eq 0 ] || die "cenários com falha: ${failed[*]}"
