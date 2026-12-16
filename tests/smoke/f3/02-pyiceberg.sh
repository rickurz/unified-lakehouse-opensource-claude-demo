#!/usr/bin/env bash
# F3 (aceite): PyIceberg cria, grava, lê e faz time travel numa tabela do Polaris, como o service
# account svc-smoke (writer em raw, bronze e silver; nunca em gold), lendo o storage só com
# credenciais temporárias do STS (ADR 0004, cenário 6) e só no prefixo da tabela.
# scripts/demo/pyiceberg-pod.sh monta a imagem (tests/integration/pyiceberg) e roda o pod.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

command -v docker >/dev/null || fail "docker não encontrado"
logs="$("$ROOT/scripts/demo/pyiceberg-pod.sh" smoke-pyiceberg smoke_pyiceberg.py 2>&1)" && phase=Succeeded || phase=Failed
# Evidências do aceite no log do pod: escopo da credencial, time travel e fim sem erro.
for mark in "credencial vendida restrita ao prefixo da tabela" "snapshots " "PYICEBERG-OK"; do
  if [ "$phase" != "Succeeded" ] || ! grep -q -F -e "$mark" <<<"$logs"; then
    k -n polaris logs deploy/polaris --tail=30 2>/dev/null | grep -e WARN -e ERROR | cut -c1-300 >&2 || true
    # Só o fim do traceback (a exceção) e as linhas de evidência já impressas.
    fail "smoke PyIceberg falhou (fase $phase, sem \"$mark\"): $(grep -e '^snapshots ' -e '^credencial ' <<<"$logs" || true) $(tail -n 3 <<<"$logs")"
  fi
done

echo "PyIceberg como svc-smoke: criar, gravar, ler e time travel ok; credencial vendida do STS só no prefixo da tabela ($(grep -e snapshots <<<"$logs"))"
