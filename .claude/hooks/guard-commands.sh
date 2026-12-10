#!/usr/bin/env bash
# PreToolUse(Bash): bloqueia comandos proibidos pelo CLAUDE.md.
#   - kubectl/helm/argocd fora do contexto kind-lakehouse
#   - tofu apply/destroy/import/state fora de infra/envs/dev
#   - qualquer comando aws
#   - git push --force (e variantes)
#   - rm -rf fora do repositório
# Exit 2 bloqueia a chamada e devolve o motivo ao Claude.
set -uo pipefail

HOOK_NAME="guard-commands"
# shellcheck source=.claude/hooks/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

KIND_CTX="kind-lakehouse"

hook_read_input
cmd="$(json_get '.tool_input.command' command)"
cwd="$(json_get '.cwd' cwd)"
[ -n "$cmd" ] || exit 0

root="$(project_dir)"
if [ -n "$cwd" ]; then
  cwd="$(norm_path "$(to_posix_path "$cwd")")"
else
  cwd="$root"
fi

# Remove aspas em volta de uma palavra.
unquote() {
  local w="$1"
  w="${w#\"}"; w="${w%\"}"
  w="${w#\'}"; w="${w%\'}"
  printf '%s' "$w"
}

# Diretório efetivo de um alvo relativo ao cwd do segmento.
resolve_path() {
  local t
  t="$(to_posix_path "$1")"
  case "$t" in
    \~ | \~/*) t="${HOME}${t#\~}" ;;
  esac
  case "$t" in
    /*) norm_path "$t" ;;
    *) norm_path "$seg_cwd/$t" ;;
  esac
}

inside_repo() {
  case "$1" in
    "$root" | "$root"/*) return 0 ;;
    *) return 1 ;;
  esac
}

check_kubectl() {
  local s="$1"
  [[ "$s" =~ --context(=|[[:space:]]+)[\"\']?${KIND_CTX}([\"\'[:space:]]|$) ]] && return 0
  [[ "$s" =~ ^kubectl[[:space:]]+(version[[:space:]]+--client|config[[:space:]]+(get-contexts|current-context)|kustomize|explain|completion|--help|help)([[:space:]]|$) ]] && return 0
  hook_block "kubectl só com --context ${KIND_CTX}. Comando: $s"
}

check_helm() {
  local s="$1"
  [[ "$s" =~ ^helm[[:space:]]+(template|lint|unittest|version|repo|dependency|dep|show|pull|package|create|search|plugin|env|completion|--help|help)([[:space:]]|$) ]] && return 0
  [[ "$s" =~ --kube-context(=|[[:space:]]+)[\"\']?${KIND_CTX}([\"\'[:space:]]|$) ]] && return 0
  hook_block "helm que acessa o cluster só com --kube-context ${KIND_CTX}. Comando: $s"
}

check_argocd() {
  local s="$1"
  [[ "$s" =~ ^argocd[[:space:]]+(version[[:space:]]+--client|completion|--help|help)([[:space:]]|$) ]] && return 0
  [[ "$s" =~ --kube-context(=|[[:space:]]+)[\"\']?${KIND_CTX}([\"\'[:space:]]|$) ]] && return 0
  [[ "$s" =~ --server(=|[[:space:]]+)[\"\']?(https?://)?[A-Za-z0-9.-]*lakehouse\.localtest\.me ]] && return 0
  hook_block "argocd só contra o Kind (--kube-context ${KIND_CTX} ou servidor *.lakehouse.localtest.me). Comando: $s"
}

check_tofu() {
  local s="$1" tool="$2"
  [[ "$s" =~ ^${tool}([[:space:]]+-chdir=[^[:space:]]+)?[[:space:]]+(apply|destroy|import|taint|untaint|force-unlock|state[[:space:]]+(rm|mv|push|replace-provider))([[:space:]]|$) ]] || return 0
  local dir="$seg_cwd"
  if [[ "$s" =~ -chdir=([^[:space:]]+) ]]; then
    dir="$(resolve_path "$(unquote "${BASH_REMATCH[1]}")")"
  fi
  case "$dir" in
    "$root"/infra/envs/dev | "$root"/infra/envs/dev/*) return 0 ;;
  esac
  hook_block "$tool com mudança de estado só em infra/envs/dev (Prod é referência, nunca apply). Diretório: $dir"
}

check_git() {
  local s="$1"
  [[ "$s" =~ ^git([[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]|$) ]] || return 0
  if [[ "$s" =~ [[:space:]](-f|--force|--force-with-lease|--force-if-includes)([[:space:]=]|$) ]] ||
    [[ "$s" =~ [[:space:]]-[a-zA-Z]*f[a-zA-Z]*([[:space:]]|$) ]] ||
    [[ "$s" =~ [[:space:]]\+[^[:space:]]+ ]]; then
    hook_block "git push forçado não é permitido. Comando: $s"
  fi
}

check_rm() {
  local s="$1"
  local -a words
  read -r -a words <<<"$s"
  local recursive=0 force=0 w
  local -a targets=()
  local end_of_opts=0
  for w in "${words[@]:1}"; do
    w="$(unquote "$w")"
    if [ "$end_of_opts" -eq 0 ] && [ "$w" = "--" ]; then end_of_opts=1; continue; fi
    if [ "$end_of_opts" -eq 0 ] && [[ "$w" == --* ]]; then
      [ "$w" = "--recursive" ] && recursive=1
      [ "$w" = "--force" ] && force=1
      continue
    fi
    if [ "$end_of_opts" -eq 0 ] && [[ "$w" == -* ]]; then
      [[ "$w" == *[rR]* ]] && recursive=1
      [[ "$w" == *f* ]] && force=1
      continue
    fi
    targets+=("$w")
  done
  [ "$recursive" -eq 1 ] && [ "$force" -eq 1 ] || return 0
  local t
  for t in "${targets[@]}"; do
    if [[ "$t" == *'$'* ]] || [[ "$t" == *'`'* ]]; then
      hook_block "rm -rf com variável ou substituição não pode ser verificado; use um caminho literal dentro do repositório. Alvo: $t"
    fi
    local abs
    abs="$(resolve_path "$t")"
    if [ "$abs" = "$root" ] || ! inside_repo "$abs"; then
      hook_block "rm -rf só dentro do repositório (e nunca a raiz dele). Alvo: $t -> $abs"
    fi
  done
}

# Divide em segmentos por ; && || | e quebras de linha.
seg_cwd="$cwd"
while IFS= read -r seg; do
  # Apara espaços e aberturas de subshell/grupo.
  seg="$(printf '%s' "$seg" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^\$*[({][[:space:]]*//')"
  [ -n "$seg" ] || continue
  # Remove prefixos que não mudam o comando efetivo.
  while :; do
    case "$seg" in
      [A-Za-z_]*=*\ *)
        if [[ "${seg%% *}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then seg="${seg#* }"; else break; fi
        ;;
      "sudo "* | "command "* | "exec "* | "time "* | "nohup "* | "env "*) seg="${seg#* }" ;;
      "mise exec -- "* | "mise x -- "*) seg="${seg#* -- }" ;;
      *) break ;;
    esac
    seg="${seg#"${seg%%[![:space:]]*}"}"
  done
  first="$(unquote "${seg%% *}")"
  first="${first##*/}"
  first="${first%.exe}"
  # Normaliza a primeira palavra (caminho absoluto ou .exe).
  rest=""
  [[ "$seg" == *" "* ]] && rest=" ${seg#* }"
  seg="${first}${rest}"

  case "$first" in
    aws) hook_block "comandos aws são proibidos: o projeto não roda nada na AWS (módulos validados só estaticamente)." ;;
    kubectl) check_kubectl "$seg" ;;
    helm) check_helm "$seg" ;;
    argocd) check_argocd "$seg" ;;
    tofu) check_tofu "$seg" tofu ;;
    terraform) check_tofu "$seg" terraform ;;
    git) check_git "$seg" ;;
    rm) check_rm "$seg" ;;
    cd | pushd)
      target="$(unquote "${rest# }")"
      [ -n "$target" ] && seg_cwd="$(resolve_path "$target")"
      ;;
  esac
done < <(printf '%s\n' "$cmd" | sed -e 's/&&/\n/g' -e 's/||/\n/g' -e 's/[;|]/\n/g')

exit 0
