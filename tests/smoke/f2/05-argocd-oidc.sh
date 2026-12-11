#!/usr/bin/env bash
# F2 (aceite, SEG-01/SEG-02): login OIDC no Argo CD pelo Keycloak, com RBAC pelo grupo do token.
# Faz o fluxo authorization code como um navegador (curl com cookies): Argo CD -> Keycloak ->
# formulário de login -> callback do Argo CD. platform-admin vira admin; analyst-vendas entra
# mas não enxerga nada. O admin local do Argo CD está desligado.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

[ -s "$CA_FILE" ] || fail "CA de Dev não exportada em $CA_FILE"
argocd="$(url_for argocd)"
tsv="$("$ROOT/scripts/cluster/credentials.sh" --tsv)" || fail "não consegui ler as credenciais"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
c() { curl -sS --cacert "$CA_FILE" --max-time 20 "$@"; }

# Login completo; deixa o cookie argocd.token em $work/<usuário>.jar.
login() {
  local user="$1" password jar page action
  password="$(awk -F '\t' -v u="$user" '$1 == u {print $3}' <<<"$tsv")"
  [ -n "$password" ] || fail "sem senha para $user"
  jar="$work/$user.jar"

  # O Argo CD lê o oidc.config sem reiniciar: espera o redirecionamento para o Keycloak.
  local i
  for i in $(seq 1 30); do
    page="$(c -L -D "$work/h1" -c "$jar" -b "$jar" "$argocd/auth/login?return_url=$argocd/applications")" || page=""
    grep -q -e 'kc-form-login' <<<"$page" && break
    [ "$i" -lt 30 ] || fail "o Argo CD não redirecionou para o formulário do Keycloak"
    sleep 5
  done

  action="$(sed -n 's/.*id="kc-form-login"[^>]*action="\([^"]*\)".*/\1/p' <<<"$page" | head -n 1)"
  [ -n "$action" ] || action="$(grep -o -e 'action="[^"]*login-actions/authenticate[^"]*"' <<<"$page" | head -n 1 | sed -e 's/^action="//' -e 's/"$//')"
  [ -n "$action" ] || fail "formulário de login do Keycloak não encontrado"
  # sed, não ${action//&amp;/&}: no bash >= 5.2 (patsub_replacement) o & da substituição é o
  # texto casado, e a URL ficava com "&amp;client_id=..." (Keycloak: invalid_code).
  # shellcheck disable=SC2001
  action="$(sed -e 's/&amp;/\&/g' <<<"$action")"

  # A senha vai por arquivo (--data-urlencode name@arquivo), fora da linha de comando.
  (umask 077 && printf '%s' "$password" >"$work/pw")
  local final
  final="$(c -v -L -D "$work/h2" -o "$work/last.html" -w '%{http_code} %{url_effective}' -c "$jar" -b "$jar" \
    --data-urlencode "username=$user" --data-urlencode "password@$work/pw" \
    --data-urlencode "credentialId=" "$action" 2>"$work/v2")" || fail "POST do login de $user falhou"
  rm -f "$work/pw"
  grep -q -e 'argocd.token' "$jar" || {
    diagnose "$final" "$jar"
    fail "$user: o Argo CD não emitiu sessão (sem cookie argocd.token)"
  }
}

# Onde o fluxo parou, sem segredos: URL final sem query (code/state), código HTTP, mensagem de
# erro da página e as linhas WARN/ERROR do Keycloak (eventos LOGIN_ERROR/CODE_TO_TOKEN_ERROR) e
# do argocd-server (troca do code pelo token).
diagnose() {
  local code="${1%% *}" url="${1#* }" jar="$2" h
  echo "parou em: HTTP $code ${url%%\?*}" >&2
  # Cookies: só nome e atributos; o valor é sempre removido.
  echo "--- respostas (status, location sem query, set-cookie sem valor)" >&2
  for h in "$work/h1" "$work/h2"; do
    echo "[${h##*/}]" >&2
    tr -d '\r' <"$h" | grep -i -e '^set-cookie:' -e '^HTTP/' -e '^location:' |
      sed -e 's/^\([Ss]et-[Cc]ookie: *[^=]*\)=[^;]*/\1=<redacted>/' -e 's/?.*//' >&2 || true
  done
  # Pedido do POST (curl -v, só no arquivo): método/caminho e nomes dos cookies enviados.
  echo "--- POST enviado (nomes dos cookies, sem valores)" >&2
  tr -d '\r' <"$work/v2" | grep -i -e '^> POST' -e '^> cookie:' -e '^> host:' -e '^\* Connected' |
    sed -e 's/?.*//' -e '/^> [Cc]ookie:/{s/=[^;]*/=<redacted>/g}' >&2 || true
  echo "--- cookie jar (domínio, path, secure, nome)" >&2
  awk -F '\t' 'NF >= 7 {print $1, $3, $4, $6}' "$jar" >&2 || true
  sed -e 's/<[^>]*>/ /g' "$work/last.html" | tr -s ' \n' ' ' |
    grep -o -i -e '\(invalid\|error\|erro\|failed\|expired\|cookie\)[^.]\{0,160\}' | head -n 3 >&2 || true
  echo "--- keycloak (WARN/ERROR)" >&2
  k -n keycloak logs deploy/keycloak --tail=200 2>/dev/null | grep -e WARN -e ERROR | tail -n 8 | cut -c1-400 >&2 || true
  echo "--- argocd-server (warn/error)" >&2
  k -n argocd logs deploy/argocd-server --tail=200 2>/dev/null | grep -i -e 'level=warn' -e 'level=error' -e oidc |
    grep -v -i -e token= -e 'code=' | tail -n 8 | cut -c1-400 >&2 || true
}

# can-i <usuário> <ação>: avalia a RBAC sobre a app keycloak do projeto lakehouse.
can_i() { c -b "$work/$1.jar" "$argocd/api/v1/account/can-i/applications/$2/lakehouse/keycloak"; }

# platform-admin: sessão com o grupo e permissão de admin.
login ana.admin
info="$(c -b "$work/ana.admin.jar" "$argocd/api/v1/session/userinfo")"
grep -q -e '"loggedIn":true' <<<"$info" || {
  # Por que o argocd-server recusou a sessão: atributos do cookie (sem valor) e logs.
  echo "--- cookies do Argo CD no jar (domínio, path, secure, nome)" >&2
  awk -F '\t' 'NF >= 7 && $1 ~ /argocd/ {print $1, $3, $4, $6, length($7) " bytes"}' "$work/ana.admin.jar" >&2 || true
  echo "--- argocd-server" >&2
  k -n argocd logs deploy/argocd-server --tail=60 2>/dev/null | grep -v -i -e 'token=' -e 'code=' -e webhook |
    tail -n 15 | cut -c1-400 >&2 || true
  fail "ana.admin não ficou logada: $info"
}
grep -q -e '"platform-admin"' <<<"$info" || fail "o token não trouxe o grupo platform-admin: $info"
grep -q -e '"yes"' <<<"$(can_i ana.admin sync)" || fail "platform-admin deveria poder sincronizar apps"
apps="$(c -b "$work/ana.admin.jar" "$argocd/api/v1/applications")"
grep -q -e '"name":"keycloak"' <<<"$apps" || fail "platform-admin deveria ver as Applications"

# data-eng: somente leitura.
login eduardo.eng
grep -q -e '"yes"' <<<"$(can_i eduardo.eng get)" || fail "data-eng deveria ter leitura"
grep -q -e '"no"' <<<"$(can_i eduardo.eng sync)" || fail "data-eng não deveria sincronizar"

# analyst-vendas: autentica, mas sem nenhum acesso no Argo CD (policy.default vazio).
login alice.analista
grep -q -e '"no"' <<<"$(can_i alice.analista get)" || fail "analyst-vendas não deveria ver apps"

# Sem usuário local admin (SEG-02).
[ "$(k -n argocd get cm argocd-cm -o jsonpath='{.data.admin\.enabled}')" = "false" ] ||
  fail "o admin local do Argo CD deveria estar desligado"

echo "OIDC pelo Keycloak ok: platform-admin admin, data-eng leitura, analyst-vendas sem acesso; admin local desligado"
