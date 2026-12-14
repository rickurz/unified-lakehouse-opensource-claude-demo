#!/usr/bin/env bash
# PreToolUse(Bash): bloqueia comandos proibidos pelo CLAUDE.md.
#   - kubectl/helm/argocd fora do contexto kind-lakehouse (ou com flags que trocam o cluster)
#   - tofu apply/destroy/import/state fora de infra/envs/dev
#   - qualquer comando aws
#   - git push --force (e variantes: refspec +, --mirror, refspec forçado em configuração)
#   - rm -rf fora do repositório
# Comandos dentro de $(...), `...`, <(...), bash -c, eval e wrappers (timeout, xargs, env,
# sudo, watch, ...) também são verificados.
# Exit 2 bloqueia a chamada e devolve o motivo ao Claude.
set -uo pipefail

HOOK_NAME="guard-commands"
# shellcheck source=.claude/hooks/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

KIND_CTX="kind-lakehouse"
# Binários vigiados (e shells/eval, que executam um comando arbitrário).
GUARDED="kubectl helm argocd tofu terraform aws git rm"
SHELLS="sh bash zsh dash ksh eval"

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

# Valor de flag sem aspas nem o fechamento de uma substituição ($(...) ou `...`).
flag_value() {
  local v
  v="$(unquote "$1")"
  v="${v%%[)\`]*}"
  unquote "$v"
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

# Verdadeiro se a flag aparece ao menos uma vez e TODAS as ocorrências apontam para o Kind
# (kubectl/helm usam o último valor: "--context kind-lakehouse --context prod" vai para prod).
only_kind_context() {
  local s="$1" flag="$2" found=0 v
  local re="(^|[[:space:]])${flag}(=|[[:space:]]+)([^[:space:]]+)(.*)$"
  while [[ "$s" =~ $re ]]; do
    v="$(flag_value "${BASH_REMATCH[3]}")"
    [ "$v" = "$KIND_CTX" ] || return 1
    found=1
    s="${BASH_REMATCH[4]}"
  done
  [ "$found" -eq 1 ]
}

# Verdadeiro se nenhuma ocorrência da flag aponta para fora do Kind (ausente também conta).
no_foreign_context() {
  local s="$1" flag="$2"
  [[ "$s" =~ (^|[[:space:]])${flag}(=|[[:space:]]|$) ]] || return 0
  only_kind_context "$s" "$flag"
}

# Servidor do Argo CD publicado no Gateway do Kind (*.lakehouse.localtest.me, com porta opcional).
is_kind_server() {
  local v
  v="$(flag_value "$1")"
  [[ "$v" =~ ^(https?://)?([A-Za-z0-9-]+\.)*lakehouse\.localtest\.me(:[0-9]+)?(/.*)?$ ]]
}

check_kubectl() {
  local s="$1"
  # Depois de um "--" isolado vêm argumentos do comando remoto (kubectl exec ... -- curl -s).
  local pre="${s%% -- *}"
  # Flags que trocam o cluster ou a identidade mesmo com --context kind-lakehouse.
  if [[ "$pre" =~ (^|[[:space:]])(--server|--cluster|--user|--token|--username|--password)(=|[[:space:]]|$) ]] ||
    [[ "$pre" =~ (^|[[:space:]])-s([^[:space:]]|[[:space:]]|$) ]]; then
    hook_block "kubectl com --server/-s, --cluster, --user ou --token troca o cluster de destino; use só --context ${KIND_CTX}. Comando: $s"
  fi
  # kubeconfig: só leitura. set-cluster/set-context/... podem apontar o contexto do Kind para outro cluster.
  local -a words
  read -r -a words <<<"$pre"
  local i=1 sub="" subsub=""
  while [ "$i" -lt "${#words[@]}" ]; do
    case "${words[$i]}" in
      --context | --kubeconfig | -n | --namespace) i=$((i + 2)) ;;
      -*) i=$((i + 1)) ;;
      *)
        sub="${words[$i]}"
        subsub="${words[$((i + 1))]:-}"
        break
        ;;
    esac
  done
  if [ "$sub" = "config" ]; then
    [[ "$subsub" =~ ^(get-contexts|current-context|view|get-clusters|get-users)$ ]] && return 0
    hook_block "kubectl config só para leitura (get-contexts, current-context, view): alterar o kubeconfig pode redirecionar o contexto ${KIND_CTX}. Comando: $s"
  fi
  only_kind_context "$pre" --context && return 0
  [[ "$s" =~ ^kubectl[[:space:]]+(version[[:space:]]+--client|kustomize|explain|completion|--help|help)([[:space:]]|$) ]] && return 0
  hook_block "kubectl só com --context ${KIND_CTX}. Comando: $s"
}

check_helm() {
  local s="$1"
  [[ "$s" =~ ^helm[[:space:]]+(template|lint|unittest|version|repo|dependency|dep|show|pull|package|create|search|plugin|env|completion|--help|help)([[:space:]]|$) ]] && return 0
  if [[ "$s" =~ (^|[[:space:]])(--kube-apiserver|--kube-token)(=|[[:space:]]|$) ]]; then
    hook_block "helm com --kube-apiserver/--kube-token troca o cluster de destino; use só --kube-context ${KIND_CTX}. Comando: $s"
  fi
  only_kind_context "$s" --kube-context && return 0
  hook_block "helm que acessa o cluster só com --kube-context ${KIND_CTX}. Comando: $s"
}

check_argocd() {
  local s="$1"
  [[ "$s" =~ ^argocd[[:space:]]+(version[[:space:]]+--client|completion|--help|help)([[:space:]]|$) ]] && return 0
  no_foreign_context "$s" --kube-context ||
    hook_block "argocd com --kube-context fora de ${KIND_CTX}. Comando: $s"

  # Todas as ocorrências de --server precisam ser do Gateway do Kind.
  local t="$s" has_server=0
  local re="(^|[[:space:]])--server(=|[[:space:]]+)([^[:space:]]+)(.*)$"
  while [[ "$t" =~ $re ]]; do
    is_kind_server "${BASH_REMATCH[3]}" ||
      hook_block "argocd --server só *.lakehouse.localtest.me. Comando: $s"
    has_server=1
    t="${BASH_REMATCH[4]}"
  done

  # argocd login <servidor>: o servidor posicional também precisa ser do Kind.
  if [[ "$s" =~ ^argocd[[:space:]]+login([[:space:]]+(.*))?$ ]]; then
    local w host=""
    for w in ${BASH_REMATCH[2]}; do
      [[ "$w" == -* ]] && continue
      host="$w"
      break
    done
    if [ -n "$host" ]; then
      is_kind_server "$host" || hook_block "argocd login só em *.lakehouse.localtest.me. Comando: $s"
      return 0
    fi
  fi

  [ "$has_server" -eq 1 ] && return 0
  # --kube-context só vale com --core ou --port-forward; sem eles o CLI usa o servidor do
  # contexto salvo em ~/.config/argocd, que pode ser outro cluster.
  if only_kind_context "$s" --kube-context &&
    [[ "$s" =~ (^|[[:space:]])(--core|--port-forward)([[:space:]=]|$) ]]; then
    return 0
  fi
  hook_block "argocd só contra o Kind (--server *.lakehouse.localtest.me, ou --kube-context ${KIND_CTX} com --core/--port-forward). Comando: $s"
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
  # Refspec forçado ou espelhamento gravados na configuração (git config / git -c) valem para
  # todo push seguinte: "git -c remote.origin.push=+HEAD:main push" ou "git config remote.origin.push +HEAD:main".
  if [[ "$s" =~ remote\.[^[:space:]=]+\.mirror ]] ||
    { [[ "$s" =~ remote\.[^[:space:]=]+\.push ]] && [[ "$s" =~ [[:space:]=\"\']\+ ]]; }; then
    hook_block "refspec forçado ou mirror em remote.*.push/mirror equivale a push forçado. Comando: $s"
  fi
  if [[ "$s" =~ ^git([[:space:]]+[^[:space:]]+)*[[:space:]]+remote[[:space:]]+add([[:space:]]|$) ]] &&
    [[ "$s" =~ [[:space:]]--mirror([[:space:]=]|$) ]]; then
    hook_block "remote com --mirror faz push forçado de todas as refs. Comando: $s"
  fi
  [[ "$s" =~ ^git([[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]|$) ]] || return 0
  if [[ "$s" =~ [[:space:]](-f|--force|--force-with-lease|--force-if-includes|--mirror)([[:space:]=]|$) ]] ||
    [[ "$s" =~ [[:space:]]-[a-zA-Z]*f[a-zA-Z]*([[:space:]]|$) ]] ||
    [[ "$s" =~ [[:space:]=]\+[^[:space:]]+ ]]; then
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

# Nome do binário de uma palavra (sem aspas, diretório, \ inicial nem .exe).
bin_name() {
  local b
  b="$(unquote "$1")"
  b="${b##*/}"
  b="${b#\\}"
  printf '%s' "${b%.exe}"
}

# Wrappers que executam o comando seguinte: devolve em `wrapped` o trecho a partir do comando
# executado, pulando as opções do wrapper (e os argumentos das opções que pedem um).
# Retorna 1 quando não há comando executado (ex.: "env", "command -v kubectl").
unwrap() {
  local name="$1" s="$2"
  local -a words
  read -r -a words <<<"$s"
  local argopts="" i=1 n="${#words[@]}" w skip_positional=0
  case "$name" in
    timeout) argopts="-s -k"; skip_positional=1 ;;
    xargs) argopts="-I -n -P -d -E -L -s -a" ;;
    watch) argopts="-n -d" ;;
    env) argopts="-u -C -S" ;;
    sudo | doas) argopts="-u -g -h -p -C -D -r -t -U" ;;
    nice) argopts="-n" ;;
    ionice) argopts="-c -n -p" ;;
    stdbuf) argopts="-i -o -e" ;;
    command) [[ "${words[1]:-}" =~ ^-[vV]$ ]] && return 1 ;;
  esac
  while [ "$i" -lt "$n" ]; do
    w="${words[$i]}"
    if [ "$w" = "--" ]; then i=$((i + 1)); break; fi
    if [[ "$w" == -* ]]; then
      [[ " $argopts " == *" $w "* ]] && i=$((i + 1))
      i=$((i + 1))
      continue
    fi
    # env/sudo aceitam atribuições antes do comando.
    if [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then i=$((i + 1)); continue; fi
    if [ "$skip_positional" -eq 1 ]; then skip_positional=0; i=$((i + 1)); continue; fi
    break
  done
  [ "$i" -lt "$n" ] || return 1
  wrapped="${words[*]:$i}"
}

# Verifica um texto de comando (linha de comando inteira, corpo de bash -c ou de eval).
check_text() {
  local text="$1" line normal="" body="" in_hd=""
  # Corpo de heredoc com delimitador entre aspas (<<'EOF') não é expandido pelo shell: crases e
  # $( ali são texto (ex.: mensagem de commit). As linhas continuam verificadas, porque
  # "bash <<'EOF'" executa o corpo, mas sem a regra de nome de comando dinâmico.
  while IFS= read -r line; do
    if [ -n "$in_hd" ]; then
      if [ "${line#"${line%%[![:space:]]*}"}" = "$in_hd" ]; then in_hd=""; else body+="$line"$'\n'; fi
      continue
    fi
    normal+="$line"$'\n'
    if [[ "$line" =~ \<\<-?[[:space:]]*[\'\"]([A-Za-z_][A-Za-z0-9_]*)[\'\"] ]]; then
      in_hd="${BASH_REMATCH[1]}"
    fi
  done <<<"$text"

  # Comandos dentro de substituições também executam: o trecho depois de cada $( <( >( ou `
  # vira um segmento extra (o segmento original continua sendo verificado inteiro).
  # Caracteres escapados (\` \$) e trechos entre aspas simples não são expandidos pelo shell
  # (ex.: script do sed com crases de markdown).
  local extra="" t
  t="$(printf '%s' "$normal" | sed -e 's/\\.//g' -e "s/'[^']*'//g")"
  while [[ "$t" =~ (\$\(|[\<\>]\(|\`)(.*)$ ]]; do
    extra+="${BASH_REMATCH[2]}"$'\n'
    t="${BASH_REMATCH[2]}"
  done

  check_segments "$normal$extra" 0
  [ -z "$body" ] || check_segments "$body" 1
}

# Verifica cada segmento de um texto. literal_only=1: texto sem expansão (heredoc com aspas).
check_segments() {
  local text="$1" literal_only="$2" seg first rest lead guarded depth var_name resolved inner target wrapped
  # Divide em segmentos por ; && || | & (sem quebrar 2>&1 nem &>) e quebras de linha.
  while IFS= read -r seg; do
    # Apara espaços e aberturas de subshell/grupo.
    # shellcheck disable=SC2016 # regex do sed: o $( é literal
    seg="$(printf '%s' "$seg" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^\$(//' -e 's/^[({][[:space:]]*//')"
    [ -n "$seg" ] || continue
    # Remove prefixos que não mudam o comando efetivo: atribuições, palavras-chave do shell
    # e wrappers que executam o comando seguinte.
    while :; do
      case "$seg" in
        [A-Za-z_]*=*\ *)
          if [[ "${seg%% *}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then seg="${seg#* }"; else break; fi
          ;;
        "if "* | "then "* | "do "* | "else "* | "elif "* | "while "* | "until "* | "! "* | "{ "* | "( "*) seg="${seg#* }" ;;
        "mise exec -- "* | "mise x -- "*) seg="${seg#* -- }" ;;
        *)
          case "$(bin_name "${seg%% *}")" in
            sudo | doas | command | exec | time | nohup | env | timeout | xargs | watch | nice | ionice | stdbuf | setsid | chronic | unbuffer)
              local wname
              wname="$(bin_name "${seg%% *}")"
              [[ "$seg" == *" "* ]] || break
              wrapped=""
              unwrap "$wname" "$seg" || { seg=""; break; }
              # xargs recebe os argumentos pela entrada: os alvos de um rm não são verificáveis.
              if [ "$wname" = "xargs" ] && [ "$(bin_name "${wrapped%% *}")" = "rm" ]; then
                hook_block "xargs rm: os alvos vêm da entrada e não podem ser verificados. Comando: $seg"
              fi
              seg="$wrapped"
              ;;
            *) break ;;
          esac
          ;;
      esac
      seg="${seg#"${seg%%[![:space:]]*}"}"
    done
    [ -n "$seg" ] || continue
    # Segmento que é só atribuição (ex.: H="/opt/bin/helm") não executa nada,
    # mas o valor é lembrado para resolver um comando chamado por variável ($H ...).
    if [[ "$seg" =~ ^([A-Za-z_][A-Za-z0-9_]*)=([^[:space:]]*)$ ]]; then
      assigned_vars="${assigned_vars}${BASH_REMATCH[1]}=$(unquote "${BASH_REMATCH[2]}")"$'\n'
      continue
    fi
    # Só fechamento de string ou substituição (ex.: `" numa string multilinha): não é comando.
    [[ "${seg%% *}" =~ ^[\`\"\'\(\)]+$ ]] && continue
    first="$(unquote "${seg%% *}")"
    # Resolve $VAR/${VAR} atribuídas no mesmo comando, inclusive em cadeia (H=$K; $H ...).
    depth=0
    while [[ "$first" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]]; do
      var_name="${BASH_REMATCH[1]}"
      resolved="$(printf '%s' "$assigned_vars" | sed -n "s/^${var_name}=//p" | tail -n 1)"
      # Variável desconhecida: pode ser qualquer binário, então não dá para liberar.
      [ -n "$resolved" ] || hook_block "comando chamado por variável não verificável (\$$var_name); use o nome do binário ou atribua a variável no mesmo comando."
      first="$(unquote "$resolved")"
      depth=$((depth + 1))
      [ "$depth" -lt 5 ] || hook_block "cadeia de variáveis longa demais para verificar: $seg"
    done
    first="${first##*/}"
    first="${first#\\}"
    # Nome do binário montado em tempo de execução (${K}ctl, kube$X, `cmd`) não é verificável.
    # Bloqueia quando começa dinâmico ou quando o trecho literal inicial pode virar um binário
    # vigiado; outros casos (ex.: linhas de texto dentro de strings multilinha) passam.
    # Variável só no diretório (ex.: "$S/helm.exe") é aceita: o binário continua literal.
    # Em heredoc com aspas não há expansão: o nome é literal (texto, não comando montado).
    [ "$literal_only" -eq 1 ] && [[ "$first" == *[\$\`\\]* ]] && continue
    # shellcheck disable=SC1003 # '\' é a barra invertida literal
    case "$first" in
      *'$'* | *'`'* | *'\'*)
        lead="${first%%[\$\`\\]*}"
        [ -n "$lead" ] || hook_block "nome de comando com variável, substituição ou escape não é verificável: $first"
        for guarded in $GUARDED $SHELLS; do
          case "$guarded" in
            "$lead"*) hook_block "nome de comando com variável, substituição ou escape não é verificável: $first" ;;
          esac
        done
        ;;
    esac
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
      eval)
        # O corpo do eval é um comando como outro qualquer.
        inner="$(unquote "${rest# }")"
        [ -z "$inner" ] || check_text "$inner"
        ;;
      sh | bash | zsh | dash | ksh)
        # bash -c "..." / sh -lc '...': verifica o comando passado como texto.
        if [[ "$rest" =~ [[:space:]]-[A-Za-z]*c[A-Za-z]*[[:space:]]+(.*)$ ]]; then
          inner="$(unquote "${BASH_REMATCH[1]}")"
          [ -z "$inner" ] || check_text "$inner"
        fi
        ;;
      cd | pushd)
        target="$(unquote "${rest# }")"
        # Opções de cd (-P, -L) não mudam o diretório de destino.
        while [[ "$target" =~ ^-[LPe@]+[[:space:]]+(.*)$ ]]; do target="$(unquote "${BASH_REMATCH[1]}")"; done
        if [ -z "$target" ]; then
          prev_cwd="$seg_cwd"
          seg_cwd="$(norm_path "$(to_posix_path "$HOME")")"
        elif [ "$target" = "-" ]; then
          local tmp="$seg_cwd"
          seg_cwd="$prev_cwd"
          prev_cwd="$tmp"
        else
          prev_cwd="$seg_cwd"
          seg_cwd="$(resolve_path "$target")"
        fi
        ;;
    esac
  done < <(printf '%s\n' "$text" |
    sed -e 's/&&/\n/g' -e 's/||/\n/g' -e 's/[;|]/\n/g' |
    sed -E -e 's/(^|[^<>])&([^>]|$)/\1\n\2/g' -e 's/(^|[^<>])&([^>]|$)/\1\n\2/g')
}

seg_cwd="$cwd"
# Sem histórico de diretórios: "cd -" antes de qualquer cd volta ao cwd do hook.
prev_cwd="$cwd"
assigned_vars=""
check_text "$cmd"

exit 0
