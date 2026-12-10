#!/usr/bin/env bash
# F1 (aceite): Argo CD acessível em HTTPS pelo Envoy Gateway, com certificado da CA de Dev.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

[ -s "$CA_FILE" ] || fail "CA de Dev não exportada em $CA_FILE"
url="$(url_for argocd)"

# Positivo: HTTPS válido com a CA de Dev (sem -k).
code="$(curl -sS -o /dev/null -w '%{http_code}' --cacert "$CA_FILE" --max-time 15 --retry 5 --retry-delay 3 --retry-all-errors "$url/healthz")" ||
  fail "HTTPS em $url falhou"
[ "$code" = "200" ] || fail "esperava 200 em $url/healthz, recebi $code"

# Negativo: sem a CA, o certificado não é confiável (não é um certificado público por engano).
if curl -sS -o /dev/null --max-time 10 "$url/healthz" 2>/dev/null; then
  fail "o certificado foi aceito sem a CA de Dev"
fi

# HTTP redireciona para HTTPS.
http_url="http://argocd.$BASE_DOMAIN"
[ "$HTTP_PORT" = "80" ] || http_url="$http_url:$HTTP_PORT"
redirect="$(curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' --max-time 10 "$http_url/")"
case "$redirect" in
  "301 https://"*) ;;
  *) fail "HTTP deveria redirecionar para HTTPS (301), recebi: $redirect" ;;
esac

echo "$url responde 200 com a CA de Dev; HTTP redireciona para HTTPS"
