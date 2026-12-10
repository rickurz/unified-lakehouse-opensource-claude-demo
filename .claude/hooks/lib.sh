#!/usr/bin/env bash
# Funções comuns dos hooks do Claude Code. Use com `source`.
# A entrada do hook chega em JSON pelo stdin; ler com hook_read_input antes de json_get.

HOOK_INPUT=""

hook_read_input() {
  HOOK_INPUT="$(cat)"
}

# json_get <filtro jq> <chave simples para o fallback>
# Usa jq quando disponível (instalado pelo mise). Sem jq, extrai um campo string
# de primeiro nível do objeto por regex. Basta para os campos que os hooks leem.
# HOOK_JSON_PARSER=sed força o fallback (usado nos testes).
json_get() {
  local filter="$1" key="$2"
  if [ "${HOOK_JSON_PARSER:-auto}" != "sed" ] && command -v jq >/dev/null 2>&1; then
    printf '%s' "$HOOK_INPUT" | jq -r "($filter) // empty"
    return
  fi
  # Junta as linhas para o caso de JSON formatado em várias linhas.
  printf '%s' "$HOOK_INPUT" | tr '\n' ' ' |
    sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"\(\([^\"\\\\]\|\\\\.\)*\)\".*/\1/p" |
    sed -e 's/\\"/"/g' -e 's/\\n/\n/g' -e 's/\\t/\t/g' -e 's/\\\\/\\/g'
}

# Caminho em formato POSIX (converte C:\x ou C:/x para /c/x no Git Bash/MSYS).
to_posix_path() {
  local p="$1"
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u -- "$p"
  else
    printf '%s\n' "$p"
  fi
}

# Normaliza um caminho absoluto resolvendo . e .. só no texto (o alvo não precisa existir).
# Equivale a `realpath -m`, que não existe no macOS.
norm_path() {
  local p="$1" part
  local -a out=()
  local IFS=/
  read -r -a parts <<<"$p"
  for part in "${parts[@]}"; do
    case "$part" in
      '' | .) ;;
      ..) [ "${#out[@]}" -gt 0 ] && unset 'out[${#out[@]}-1]' ;;
      *) out+=("$part") ;;
    esac
  done
  printf '/%s\n' "${out[*]}"
}

project_dir() {
  local d="${CLAUDE_PROJECT_DIR:-}"
  [ -n "$d" ] || d="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  norm_path "$(to_posix_path "$d")"
}

# Bloqueia a chamada: o motivo volta ao Claude (exit 2 em PreToolUse).
hook_block() {
  printf 'Bloqueado por %s: %s\n' "${HOOK_NAME:-hook}" "$1" >&2
  exit 2
}
