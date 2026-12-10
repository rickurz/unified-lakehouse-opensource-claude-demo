#!/usr/bin/env bash
# Lint dos arquivos alterados em relação ao HEAD (incluindo não rastreados).
# Rápido o bastante para rodar ao fim de cada turno do Claude Code (hook Stop).
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

mapfile -t files < <(
  { git diff --name-only --diff-filter=ACMR HEAD; git ls-files --others --exclude-standard; } |
    sort -u | while read -r f; do [ -f "$f" ] && echo "$f"; done
)

if [ "${#files[@]}" -eq 0 ]; then
  echo "lint-fast: nenhum arquivo alterado."
  exit 0
fi

exec pre-commit run --files "${files[@]}"
