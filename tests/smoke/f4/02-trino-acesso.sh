#!/usr/bin/env bash
# F4: login OIDC, autorização por grupo e auditoria no Trino (RF-08, SEG-02, SEG-05, SEG-17). Cria
# tabelas vazias em raw, bronze e silver como svc-smoke e roda tests/integration/trino.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

[ -s "$CA_FILE" ] || fail "CA de Dev não exportada em $CA_FILE"
command -v uv >/dev/null || fail "uv não encontrado (make tools)"
SMOKE_WORK="$(mktemp -d)"
api=/api/catalog/v1/lakehouse/namespaces
table="smoke_trino_$(date +%s)"
schema='{"type":"struct","fields":[{"id":1,"name":"id","type":"long","required":false}]}'
created=()

cleanup() {
  local ns
  for ns in "${created[@]}"; do
    polaris_call svc-smoke DELETE "$api/$ns/tables/$table?purgeRequested=true" >/dev/null 2>&1 || true
  done
  rm -rf "$SMOKE_WORK"
}
trap cleanup EXIT

client_token svc-smoke smoke-tests smoke-svc-smoke
for ns in raw bronze silver; do
  code="$(polaris_call svc-smoke POST "$api/$ns/tables" "{\"name\":\"$table\",\"schema\":$schema}")"
  [ "$code" = "200" ] || fail "svc-smoke não criou $ns.$table (HTTP $code)"
  created+=("$ns")
done

TABELA_RAW="$table" TABELA_BRONZE="$table" TABELA_SILVER="$table" PYTHONPATH="$ROOT/demo" \
  uv run --quiet --frozen --project "$ROOT/demo" \
  pytest -q --tb=short --no-header -p no:cacheprovider --rootdir "$ROOT/tests/integration/trino" "$ROOT/tests/integration/trino" ||
  fail "testes de acesso do Trino falharam"

echo "Trino: login OIDC, leitura por grupo, sem escrita nem personificação, e auditoria com o usuário real"
