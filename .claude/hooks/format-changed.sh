#!/usr/bin/env bash
# PostToolUse(Edit|Write|MultiEdit): formata o arquivo alterado.
# Nunca falha: ferramenta ausente ou erro de formatação ficam para o lint.
set -uo pipefail

HOOK_NAME="format-changed"
# shellcheck source=.claude/hooks/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

hook_read_input
file="$(json_get '.tool_input.file_path' file_path)"
[ -n "$file" ] || exit 0
path="$(to_posix_path "$file")"
[ -f "$path" ] || exit 0

has() { command -v "$1" >/dev/null 2>&1; }

case "$path" in
  */gitops/charts/*/templates/*) exit 0 ;; # templates Helm não são YAML puro
  *.tf | *.tfvars | *.tftest.hcl) has tofu && tofu fmt "$path" >/dev/null 2>&1 ;;
  *.py) has ruff && ruff format --quiet "$path" >/dev/null 2>&1 ;;
  *.yaml | *.yml | *.json) has prettier && prettier --write --log-level warn "$path" >/dev/null 2>&1 ;;
  *.rego) has opa && opa fmt -w "$path" >/dev/null 2>&1 ;;
esac
exit 0
