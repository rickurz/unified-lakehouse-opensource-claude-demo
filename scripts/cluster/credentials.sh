#!/usr/bin/env bash
# make credentials: mostra os usuários de demonstração e as senhas geradas no bootstrap, lidas do
# OpenBao (lakehouse/demo/users/<usuário>). Nada é gravado em disco além do arquivo temporário
# do cabeçalho com o token (modo 600, apagado na saída).
#   --tsv   saída "usuário<TAB>grupo<TAB>senha", para os testes de smoke.
set -euo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

format="table"
[ "${1:-}" = "--tsv" ] && format="tsv"

[ -s "$KUBECONFIG_FILE" ] || die "cluster não encontrado: rode 'make up' antes."
command -v curl >/dev/null || die "curl não encontrado."

# Usuários declarados em infra/envs/dev/demo-users.yaml (chaves de 2 espaços sob users:).
users="$(awk '/^users:/ {in_users = 1; next} in_users && /^  [a-z0-9._-]+:$/ {sub(/:$/, "", $1); print $1}' \
  "$ROOT/infra/envs/dev/demo-users.yaml")"
[ -n "$users" ] || die "nenhum usuário em infra/envs/dev/demo-users.yaml"

header="$(mktemp)"
cleanup() {
  rm -f "$header"
  openbao_forward_stop
}
trap cleanup EXIT
chmod 600 "$header"
printf 'X-Vault-Token: %s\n' "$(k -n openbao get secret openbao-root-token -o jsonpath='{.data.token}' | base64 -d)" >"$header"

mkdir -p "$WORK_DIR"
openbao_forward_start

field() { sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }

rows=""
for u in $users; do
  body="$(curl -fsS -H "@$header" "$OPENBAO_ADDR/v1/lakehouse/data/demo/users/$u")" ||
    die "usuário $u não encontrado no OpenBao: rode 'make up' (a stack secrets gera as senhas)."
  group="$(printf '%s' "$body" | field group)"
  password="$(printf '%s' "$body" | field password)"
  [ -n "$password" ] || die "senha vazia para $u no OpenBao"
  rows+="$u"$'\t'"$group"$'\t'"$password"$'\n'
done

if [ "$format" = "tsv" ]; then
  printf '%s' "$rows"
  exit 0
fi

printf '\nUsuários de demonstração (realm lakehouse; senhas geradas no bootstrap, guardadas no OpenBao)\n\n'
printf '%s' "$rows" | awk -F '\t' 'BEGIN {printf "  %-16s %-16s %s\n", "USUÁRIO", "GRUPO", "SENHA"} {printf "  %-16s %-16s %s\n", $1, $2, $3}'
cat <<EOF

Login:    $(service_url argocd) (botão "LOG IN VIA KEYCLOAK")
Trino:    $(service_url trino)
Conta:    $(service_url keycloak)/realms/lakehouse/account
CA:       $CA_FILE
EOF
