#!/usr/bin/env bash
# PreToolUse(Edit|Write|MultiEdit): bloqueia escrita em arquivos sensíveis
# (*.tfstate, .env, kubeconfig) e conteúdo que o gitleaks marque como segredo.
set -uo pipefail

HOOK_NAME="guard-files"
# shellcheck source=.claude/hooks/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

hook_read_input
file="$(json_get '.tool_input.file_path' file_path)"
[ -n "$file" ] || exit 0

path="$(to_posix_path "$file")"
base="${path##*/}"

case "$base" in
  *.tfstate | *.tfstate.* | *.tfstate.backup)
    hook_block "state do OpenTofu nunca é editado à mão: $file" ;;
  .env.example) ;;
  .env | .env.*)
    hook_block "arquivos .env não são escritos pelo Claude; segredos vivem no OpenBao: $file" ;;
  kubeconfig | *.kubeconfig | kubeconfig.*)
    hook_block "kubeconfig não é editado pelo Claude: $file" ;;
esac
case "$path" in
  */.kube/*) hook_block "kubeconfig não é editado pelo Claude: $file" ;;
esac

# Conteúdo novo: Write.content, Edit.new_string ou MultiEdit.edits[].new_string.
if ! command -v jq >/dev/null 2>&1 || [ "${HOOK_JSON_PARSER:-auto}" = "sed" ]; then
  echo "guard-files: jq ausente, varredura de segredos pulada (rode 'mise install')." >&2
  exit 0
fi
content="$(printf '%s' "$HOOK_INPUT" | jq -r '[.tool_input.content, .tool_input.new_string, (.tool_input.edits[]?.new_string)] | map(select(. != null)) | join("\n")')"
[ -n "$content" ] || exit 0

if ! command -v gitleaks >/dev/null 2>&1; then
  echo "guard-files: gitleaks ausente, varredura de segredos pulada (rode 'mise install')." >&2
  exit 0
fi

root="$(project_dir)"
args=(stdin --no-banner --redact --log-level error --exit-code 1)
[ -f "$root/.gitleaks.toml" ] && args+=(--config "$root/.gitleaks.toml")
if ! report="$(printf '%s' "$content" | gitleaks "${args[@]}" 2>&1)"; then
  hook_block "o gitleaks encontrou um possível segredo no conteúdo de $file. Use OpenBao + ExternalSecret.
$report"
fi
exit 0
