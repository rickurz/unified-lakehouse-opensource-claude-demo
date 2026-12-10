#!/usr/bin/env bash
# shellcheck disable=SC2034 # variáveis usadas pelos scripts que fazem source
# Funções comuns dos scripts de cluster. Use com `source`.

ROOT="$(git rev-parse --show-toplevel)"
STATE_DIR="$ROOT/infra/envs/dev/.state"
WORK_DIR="$STATE_DIR/work"
KUBECONFIG_FILE="$WORK_DIR/kubeconfig"
KUBE_CONTEXT="${KUBE_CONTEXT:-kind-lakehouse}"
CLUSTER_NAME="${KIND_CLUSTER_NAME:-lakehouse}"
BASE_DOMAIN="${BASE_DOMAIN:-lakehouse.localtest.me}"
HTTPS_PORT="${HTTPS_PORT:-443}"
HTTP_PORT="${HTTP_PORT:-80}"
CA_FILE="$WORK_DIR/lakehouse-dev-ca.crt"

log() { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf '\033[1;31merro:\033[0m %s\n' "$*" >&2; exit 1; }

# kubectl sempre no contexto do Kind do projeto (regra do CLAUDE.md).
k() { kubectl --kubeconfig "$KUBECONFIG_FILE" --context "$KUBE_CONTEXT" "$@"; }

# URL do serviço publicado no Gateway, com a porta só quando não é a padrão.
service_url() {
  local host="$1.$BASE_DOMAIN"
  if [ "$HTTPS_PORT" = "443" ]; then
    printf 'https://%s' "$host"
  else
    printf 'https://%s:%s' "$host" "$HTTPS_PORT"
  fi
}

# Passphrase do state (pbkdf2): gerada uma vez por máquina, fora do Git.
ensure_state_passphrase() {
  mkdir -p "$STATE_DIR"
  chmod 700 "$STATE_DIR"
  local f="$STATE_DIR/passphrase"
  if [ ! -s "$f" ]; then
    (umask 077 && head -c 32 /dev/urandom | base64 | tr -d '\n' >"$f")
  fi
  TF_VAR_state_passphrase="$(cat "$f")"
  export TF_VAR_state_passphrase
}

# Roda tofu numa stack de Dev. A saída completa vai para .state/logs/ (fora do Git): o plano
# mostra atributos não marcados como sensíveis pelos providers (ex.: kubeconfig com a chave
# do cliente, no provider kind) e não pode aparecer no terminal nem em log público de CI.
# No terminal ficam só o progresso por recurso, erros e o resumo.
tofu_stack() {
  local stack="$1"
  shift
  local logs="$STATE_DIR/logs"
  mkdir -p "$logs"
  local log="$logs/$stack-$1.log"
  (umask 077 && : >"$log")
  local rc=0
  (cd "$ROOT/infra/envs/dev/$stack" && tofu init -input=false -no-color >>"$log" 2>&1 && tofu "$@" -input=false -no-color >>"$log" 2>&1) || rc=$?
  grep -E '^(module\.[^ ]+: (Creating|Creation complete|Destroying|Destruction complete|Modifying|Modifications complete)|Apply complete!|Destroy complete!|Plan: |Error: |│ )' "$log" | grep -vE 'BEGIN|PRIVATE|-data:' || true
  if [ "$rc" -ne 0 ]; then
    # Diagnóstico (com -no-color o tofu não usa o prefixo │), sem material de chave.
    sed -n '/^Error: /,$p' "$log" | grep -vE 'BEGIN|PRIVATE|-data:|^ +[A-Za-z0-9+/=]{40,}$' | head -n 80 >&2 || true
    echo "tofu $1 na stack $stack falhou (código $rc). Log completo: $log" >&2
  fi
  return "$rc"
}
