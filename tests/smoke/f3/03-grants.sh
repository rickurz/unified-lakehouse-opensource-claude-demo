#!/usr/bin/env bash
# F3 (aceite): RBAC do Polaris a partir de governance/polaris (SEG-03, SEG-04, SEG-05).
#   - analista sem grant em raw recebe 403 no loadTable;
#   - nenhum grupo humano escreve em gold: analista e data-eng recebem 403 ao criar tabela;
#   - o mesmo analista lê silver (o grant existe), para provar que o 403 vem da falta de grant.
# Usuários entram pelo Keycloak (authorization code no client pyiceberg); o svc-smoke prepara as
# tabelas e as apaga no fim.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

[ -s "$CA_FILE" ] || fail "CA de Dev não exportada em $CA_FILE"
SMOKE_WORK="$(mktemp -d)"
api=/api/catalog/v1/lakehouse/namespaces
suffix="$(date +%s)"
schema='{"type":"struct","fields":[{"id":1,"name":"id","type":"long","required":true}]}'
created=()

cleanup() {
  local t
  for t in "${created[@]}"; do
    polaris_call svc-smoke DELETE "$api/${t%%.*}/tables/${t#*.}?purgeRequested=true" >/dev/null 2>&1 || true
  done
  rm -rf "$SMOKE_WORK"
}
trap cleanup EXIT

create_table() { # <quem> <namespace> <tabela> -> status HTTP
  polaris_call "$1" POST "$api/$2/tables" "{\"name\":\"$3\",\"schema\":$schema}"
}
expect() { # <esperado> <obtido> <mensagem>
  [ "$2" = "$1" ] || fail "$3: esperava HTTP $1, veio $2 ($(head -c 300 "$SMOKE_WORK/last.json"))"
}

# Tabelas de teste em raw e silver, criadas pelo svc-smoke (writer em raw, bronze e silver).
client_token svc-smoke smoke-tests smoke-svc-smoke
for ns in raw silver; do
  expect 200 "$(create_table svc-smoke "$ns" "smoke_grants_$suffix")" "svc-smoke cria $ns.smoke_grants_$suffix"
  created+=("$ns.smoke_grants_$suffix")
done

user_token alice.analista
user_token eduardo.eng

# analyst-vendas: sem grant em raw -> 403; com grant em silver -> 200.
expect 403 "$(polaris_call alice.analista GET "$api/raw/tables/smoke_grants_$suffix")" "analyst-vendas lê raw"
expect 200 "$(polaris_call alice.analista GET "$api/silver/tables/smoke_grants_$suffix")" "analyst-vendas lê silver"

# SEG-05: nenhum humano escreve em gold, nem o data-eng (que só lê gold).
expect 403 "$(create_table alice.analista gold "smoke_gold_$suffix")" "analyst-vendas cria tabela em gold"
expect 403 "$(create_table eduardo.eng gold "smoke_gold_$suffix")" "data-eng cria tabela em gold"
# ...mas o data-eng escreve em bronze (o 403 acima não é falha geral de escrita).
expect 200 "$(create_table eduardo.eng bronze "smoke_eng_$suffix")" "data-eng cria tabela em bronze"
created+=("bronze.smoke_eng_$suffix")

echo "RBAC do Polaris ok: analista 403 em raw e 200 em silver; analista e data-eng 403 em gold; data-eng escreve em bronze"
