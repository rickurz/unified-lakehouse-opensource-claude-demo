#!/usr/bin/env bash
# SessionStart(compact): depois de uma compactação, devolve ao contexto a fase atual
# e o docs/STATUS.md. O stdout de SessionStart é adicionado ao contexto do Claude.
set -uo pipefail

# shellcheck source=.claude/hooks/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
root="$(project_dir)"
cd "$root" || exit 0

branch="$(git branch --show-current 2>/dev/null || true)"
phase=""
if [[ "$branch" =~ ^fase/(F[0-9]+) ]]; then
  phase="${BASH_REMATCH[1]}"
fi

echo "## Contexto reinjetado após compactação"
echo "- Branch: ${branch:-desconhecida}"
echo "- Fase em andamento: ${phase:-não identificada pela branch (padrão: fase/Fx-nome)}"
echo "- Requisitos: docs/PRD.md (seção da fase ${phase:-atual}). Regras: CLAUDE.md e .claude/rules/."
echo
if [ -f docs/STATUS.md ]; then
  echo "### docs/STATUS.md"
  cat docs/STATUS.md
else
  echo "docs/STATUS.md não encontrado."
fi
exit 0
