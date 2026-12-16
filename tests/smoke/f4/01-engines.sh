#!/usr/bin/env bash
# F4: postura de segurança das engines (cenário 6, SEG-02, SEG-15; ADR 0005).
#   - nenhum pod ou Secret de trino, spark e spark-operator tem chave de storage;
#   - o Trino recusa quem chega sem token, por HTTP direto com usuário no cabeçalho e com token
#     emitido para outro serviço (audiência polaris);
#   - o operador do Spark só age no namespace spark.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

[ -s "$CA_FILE" ] || fail "CA de Dev não exportada em $CA_FILE"
SMOKE_WORK="$(mktemp -d)"
trap 'rm -rf "$SMOKE_WORK"' EXIT
trino="$(url_for trino)"

# Cenário 6: nomes de chaves dos Secrets e variáveis dos pods, sem ler nenhum valor.
for ns in trino spark spark-operator; do
  # shellcheck disable=SC2016 # $n, $key e $v são do go-template, não do shell
  names="$(k -n "$ns" get secrets -o go-template='{{range .items}}{{$n := .metadata.name}}{{range $key, $v := .data}}{{$n}}/{{$key}}{{"\n"}}{{end}}{{end}}')"
  names+=$'\n'"$(k -n "$ns" get pods -o go-template='{{range .items}}{{range .spec.initContainers}}{{range .env}}{{.name}}{{"\n"}}{{end}}{{range .envFrom}}envFrom:{{.}}{{"\n"}}{{end}}{{end}}{{range .spec.containers}}{{range .env}}{{.name}}{{"\n"}}{{end}}{{range .envFrom}}envFrom:{{.}}{{"\n"}}{{end}}{{end}}{{end}}')"
  if leaked="$(grep -i -E -e 'access.?key|secret.?key|^AWS_|^S3_|seaweed|^envFrom:' <<<"$names")"; then
    fail "credencial de storage no namespace $ns: $leaked"
  fi
done

statement() { # <argumentos extras do curl...> -> status HTTP de POST /v1/statement
  curl -sS --cacert "$CA_FILE" --max-time 20 -o /dev/null -w '%{http_code}' --data 'SELECT 1' "$@" "$trino/v1/statement"
}
code="$(statement)"
[ "$code" = "401" ] || fail "Trino sem token devolveu HTTP $code; esperava 401"
code="$(statement -H 'X-Trino-User: ana.admin')"
[ "$code" = "401" ] || fail "Trino aceitou usuário no cabeçalho sem token (HTTP $code)"

# Porta 8080 sem TLS, de dentro do pod: allow-insecure-over-http=false.
code="$(k -n trino exec deploy/trino-coordinator -c trino-coordinator -- \
  curl -s -o /dev/null -w '%{http_code}' -H 'X-Trino-User: ana.admin' --data 'SELECT 1' http://localhost:8080/v1/statement)"
case "$code" in 401 | 403) ;; *) fail "Trino por HTTP direto devolveu $code; esperava 401 ou 403" ;; esac

# Token válido do realm, mas emitido para o Polaris.
user_token alice.analista
(umask 077 && printf 'Authorization: Bearer %s\n' "$(cat "$SMOKE_WORK/alice.analista.token")" >"$SMOKE_WORK/hdr")
code="$(statement -H "@$SMOKE_WORK/hdr")"
[ "$code" = "401" ] || fail "Trino aceitou token com audiência polaris (HTTP $code)"

# Operador do Spark: Role no namespace spark e em nenhum outro.
sa=system:serviceaccount:spark-operator:spark-operator
[ "$(k auth can-i create pods --as="$sa" -n spark || true)" = "yes" ] || fail "o operador do Spark não cria pods em spark"
for ns in trino polaris default; do
  [ "$(k auth can-i create pods --as="$sa" -n "$ns" || true)" = "no" ] || fail "o operador do Spark cria pods em $ns"
done
[ "$(k auth can-i get secrets --as="$sa" -n spark || true)" = "no" ] || fail "o operador do Spark lê Secrets em spark"

echo "engines sem chave de storage; Trino recusa sem token, HTTP direto e audiência alheia; operador restrito ao namespace spark"
