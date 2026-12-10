#!/usr/bin/env bash
# Stop: roda `make lint-fast`. Se falhar, devolve o erro ao Claude (exit 2) para
# que ele corrija antes de encerrar. Na segunda tentativa seguida (stop_hook_active)
# não bloqueia de novo, para evitar laço; o erro segue visível para o usuário.
set -uo pipefail

HOOK_NAME="stop-lint"
# shellcheck source=.claude/hooks/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

hook_read_input
cd "$(project_dir)" || exit 0

for tool in make pre-commit; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "stop-lint: '$tool' ausente; lint pulado. Rode 'make tools' (mise) para ativar." >&2
    exit 0
  fi
done

if output="$(make lint-fast 2>&1)"; then
  exit 0
fi

if printf '%s' "$HOOK_INPUT" | tr '\n' ' ' | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
  printf 'stop-lint: make lint-fast ainda falha:\n%s\n' "$(printf '%s' "$output" | tail -n 40)" >&2
  exit 0
fi

printf 'make lint-fast falhou. Corrija antes de encerrar:\n%s\n' "$(printf '%s' "$output" | tail -n 60)" >&2
exit 2
