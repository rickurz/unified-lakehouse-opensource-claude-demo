#!/usr/bin/env bash
# Funções comuns dos testes de smoke. Variáveis exportadas por scripts/cluster/smoke.sh.
set -euo pipefail

k() { kubectl --kubeconfig "$KUBECONFIG_FILE" --context "$KUBE_CONTEXT" "$@"; }
fail() { echo "FALHA: $*" >&2; exit 1; }

url_for() {
  if [ "$HTTPS_PORT" = "443" ]; then
    printf 'https://%s.%s' "$1" "$BASE_DOMAIN"
  else
    printf 'https://%s.%s:%s' "$1" "$BASE_DOMAIN" "$HTTPS_PORT"
  fi
}

# Imagem fixada no versions.lock.yaml (repo:tag@digest) de um componente.
lock_image() {
  local repo="$1"
  local found
  # Entradas em bloco: "- repo: X" seguida de "tag:" e "digest:".
  found="$(awk -v r="$repo" '
    $1 == "-" && $2 == "repo:" { hit = ($3 == r); next }
    hit && $1 == "tag:" { gsub(/"/, "", $2); tag = $2 }
    hit && $1 == "digest:" { gsub(/"/, "", $2); print tag "@" $2; exit }
  ' "$ROOT/versions.lock.yaml")"
  [ -n "$found" ] || fail "imagem $repo não está no versions.lock.yaml"
  printf '%s:%s' "$repo" "$found"
}

# Pod de teste compatível com PSS restricted, com wget/nslookup (busybox da imagem alpine do registry).
probe_pod() {
  local ns="$1" name="$2"
  local image
  image="$(lock_image docker.io/library/registry)"
  k -n "$ns" delete pod "$name" --ignore-not-found --wait=true >/dev/null
  k -n "$ns" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $name
  labels: { app.kubernetes.io/name: smoke-probe }
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    runAsGroup: 65534
    seccompProfile: { type: RuntimeDefault }
  containers:
    - name: probe
      image: $image
      command: ["sleep", "300"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
      resources:
        requests: { cpu: 10m, memory: 16Mi }
        limits: { memory: 32Mi }
EOF
  k -n "$ns" wait --for=condition=Ready "pod/$name" --timeout=120s >/dev/null
}

# --- OIDC e Polaris (F3) ---------------------------------------------------------------------
# Segredos (client secret, senha, token) só em arquivos de $SMOKE_WORK (modo 600), nunca em argv
# nem no log. Quem usa estas funções cria SMOKE_WORK (mktemp -d) e o apaga no trap.

token_url() { printf '%s/realms/lakehouse/protocol/openid-connect/token' "$(url_for keycloak)"; }

# Copia um campo de um Secret do Kind para um arquivo de $SMOKE_WORK.
secret_to_file() {
  local ns="$1" name="$2" key="$3" out="$4"
  (umask 077 && k -n "$ns" get secret "$name" -o "go-template={{index .data \"$key\" | base64decode}}" >"$out") ||
    fail "Secret $ns/$name sem a chave $key"
  [ -s "$out" ] || fail "Secret $ns/$name: $key vazio"
}

# Token de client credentials de um client de serviço; grava em $SMOKE_WORK/<client>.token.
client_token() {
  local client="$1" secret_ns="$2" secret_name="$3" body
  secret_to_file "$secret_ns" "$secret_name" clientSecret "$SMOKE_WORK/$client.secret"
  body="$(curl -sS --cacert "$CA_FILE" --max-time 20 \
    --data-urlencode grant_type=client_credentials --data-urlencode "client_id=$client" \
    --data-urlencode "client_secret@$SMOKE_WORK/$client.secret" "$(token_url)")" || fail "token de $client: falha de rede"
  (umask 077 && sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p' <<<"$body" >"$SMOKE_WORK/$client.token")
  [ -s "$SMOKE_WORK/$client.token" ] || fail "Keycloak não emitiu token para $client: $(grep -o -e '"error[_a-z]*":"[^"]*"' <<<"$body" | head -n 2 || true)"
}

# Token de um usuário de demonstração pelo client pyiceberg (authorization code com PKCE S256, como
# um cliente Python: formulário do Keycloak e redirect para o callback local, que não precisa
# existir). Grava em $SMOKE_WORK/<usuário>.token.
user_token() {
  local user="$1" password jar page action location code body verifier challenge
  local redirect="http://localhost:8765/callback"
  password="$("$ROOT/scripts/cluster/credentials.sh" --tsv | awk -F '\t' -v u="$user" '$1 == u {print $3}')" ||
    fail "não consegui ler as credenciais"
  [ -n "$password" ] || fail "sem senha para $user (make credentials)"
  jar="$SMOKE_WORK/$user.jar"
  # PKCE: verifier aleatório (43+ caracteres base64url) e challenge = base64url(sha256(verifier)).
  verifier="$(openssl rand -base64 48 | tr -d "=\r\n" | tr "+/" "-_")"
  challenge="$(printf "%s" "$verifier" | openssl dgst -binary -sha256 | openssl base64 -A | tr -d "=" | tr "+/" "-_")"
  page="$(curl -sS --cacert "$CA_FILE" --max-time 20 -c "$jar" -b "$jar" -G \
    --data-urlencode client_id=pyiceberg --data-urlencode response_type=code \
    --data-urlencode scope=openid --data-urlencode "redirect_uri=$redirect" --data-urlencode state=smoke \
    --data-urlencode code_challenge_method=S256 --data-urlencode "code_challenge=$challenge" \
    "$(url_for keycloak)/realms/lakehouse/protocol/openid-connect/auth")" || fail "$user: página de login inacessível"
  action="$(grep -o -e 'action="[^"]*login-actions/authenticate[^"]*"' <<<"$page" | head -n 1 | sed -e 's/^action="//' -e 's/"$//')"
  [ -n "$action" ] || fail "$user: formulário de login do Keycloak não encontrado"
  # shellcheck disable=SC2001 # ver 05-argocd-oidc.sh: ${//} com & quebra no bash >= 5.2
  action="$(sed -e 's/&amp;/\&/g' <<<"$action")"
  (umask 077 && printf '%s' "$password" >"$SMOKE_WORK/$user.pw")
  location="$(curl -sS --cacert "$CA_FILE" --max-time 20 -c "$jar" -b "$jar" -o /dev/null -w '%{redirect_url}' \
    --data-urlencode "username=$user" --data-urlencode "password@$SMOKE_WORK/$user.pw" \
    --data-urlencode "credentialId=" "$action")" || fail "$user: POST do login falhou"
  rm -f "$SMOKE_WORK/$user.pw"
  case "$location" in
    "$redirect"*) ;;
    *) fail "$user: o Keycloak não redirecionou para o callback (${location%%\?*})" ;;
  esac
  code="$(sed -n 's/.*[?&]code=\([^&]*\).*/\1/p' <<<"$location")"
  [ -n "$code" ] || fail "$user: callback sem code"
  (umask 077 && printf '%s' "$code" >"$SMOKE_WORK/$user.code")
  secret_to_file smoke-tests smoke-pyiceberg clientSecret "$SMOKE_WORK/pyiceberg.secret"
  body="$(curl -sS --cacert "$CA_FILE" --max-time 20 \
    --data-urlencode grant_type=authorization_code --data-urlencode client_id=pyiceberg \
    --data-urlencode "client_secret@$SMOKE_WORK/pyiceberg.secret" --data-urlencode "code@$SMOKE_WORK/$user.code" \
    --data-urlencode "code_verifier=$verifier" --data-urlencode "redirect_uri=$redirect" "$(token_url)")" ||
    fail "$user: troca do code falhou"
  rm -f "$SMOKE_WORK/$user.code"
  (umask 077 && sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p' <<<"$body" >"$SMOKE_WORK/$user.token")
  [ -s "$SMOKE_WORK/$user.token" ] || fail "$user: Keycloak não emitiu token: $(grep -o -e '"error[_a-z]*":"[^"]*"' <<<"$body" | head -n 2 || true)"
}

# Chamada à API do Polaris pela URL pública com o token de $SMOKE_WORK/<quem>.token; imprime o
# status HTTP e deixa o corpo em $SMOKE_WORK/last.json. O token vai por arquivo de cabeçalho.
polaris_call() {
  local who="$1" method="$2" path="$3" data="${4:-}"
  (umask 077 && printf 'Authorization: Bearer %s\n' "$(cat "$SMOKE_WORK/$who.token")" >"$SMOKE_WORK/$who.hdr")
  local args=(-sS --cacert "$CA_FILE" --max-time 30 -o "$SMOKE_WORK/last.json" -w '%{http_code}' -X "$method" -H "@$SMOKE_WORK/$who.hdr")
  [ -n "$data" ] && args+=(-H 'Content-Type: application/json' --data "$data")
  curl "${args[@]}" "$(url_for polaris)$path"
}
