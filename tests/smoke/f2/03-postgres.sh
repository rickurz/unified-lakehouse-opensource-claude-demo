#!/usr/bin/env bash
# F2: Cluster CNPG saudável com um banco e um role por serviço (Polaris, Keycloak, Superset).
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

phase="$(k -n postgres get clusters.postgresql.cnpg.io lakehouse-pg -o jsonpath='{.status.phase}')"
[ "$phase" = "Cluster in healthy state" ] || fail "Cluster lakehouse-pg: $phase"

for db in keycloak polaris superset; do
  applied="$(k -n postgres get databases.postgresql.cnpg.io "lakehouse-pg-$db" -o jsonpath='{.status.applied}')"
  [ "$applied" = "true" ] || fail "banco $db não aplicado (status.applied=$applied)"
done

reconciled="$(k -n postgres get clusters.postgresql.cnpg.io lakehouse-pg -o jsonpath='{.status.managedRolesStatus.byStatus.reconciled}')"
for role in keycloak polaris superset; do
  grep -q -e "\"$role\"" <<<"$reconciled" || fail "role $role não reconciliado ($reconciled)"
done

# Sem superusuário exposto: o Secret do superuser não é gerado.
if k -n postgres get secret lakehouse-pg-superuser -o name >/dev/null 2>&1; then
  fail "o Secret do superusuário não deveria existir (enableSuperuserAccess: false)"
fi

echo "lakehouse-pg saudável; bancos e roles keycloak, polaris e superset reconciliados"
