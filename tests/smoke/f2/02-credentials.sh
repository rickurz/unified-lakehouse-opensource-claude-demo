#!/usr/bin/env bash
# F2 (aceite): `make credentials` mostra as senhas geradas no bootstrap; nenhuma delas está no Git.
# As senhas nunca são impressas por este teste nem passam pela linha de comando: o git grep lê
# os padrões de um arquivo temporário modo 600.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
chmod 700 "$work"

# A saída tem senhas: nunca ecoar no log (público no CI).
table="$(make -s -C "$ROOT" credentials 2>/dev/null)" || fail "make credentials falhou (rode-o à mão para ver o erro)"
tsv="$("$ROOT/scripts/cluster/credentials.sh" --tsv 2>/dev/null)" || fail "credentials.sh --tsv falhou"

expected="ana.admin:platform-admin eduardo.eng:data-eng alice.analista:analyst-vendas sergio.steward:steward"
: >"$work/patterns"
for pair in $expected; do
  user="${pair%%:*}"
  group="${pair##*:}"
  grep -q -e "$user" <<<"$table" || fail "make credentials não mostra o usuário $user"
  line="$(awk -F '\t' -v u="$user" '$1 == u' <<<"$tsv")"
  [ -n "$line" ] || fail "usuário $user ausente no OpenBao"
  [ "$(cut -f2 <<<"$line")" = "$group" ] || fail "$user deveria estar no grupo $group"
  password="$(cut -f3 <<<"$line")"
  [ "${#password}" -ge 20 ] || fail "senha de $user curta demais (${#password} caracteres)"
  printf '%s\n' "$password" >>"$work/patterns"
done

# Chaves S3 do Polaris (identidades do gateway S3, -s3.config).
k -n seaweedfs get secret seaweedfs-s3-config -o jsonpath='{.data.seaweedfs_s3_config}' | base64 -d |
  grep -o -e '"\(accessKey\|secretKey\)":"[^"]*"' | sed -e 's/^"[a-zA-Z]*":"//' -e 's/"$//' >>"$work/patterns"
[ "$(grep -c . "$work/patterns")" -ge 6 ] || fail "chaves S3 do Polaris não materializadas no namespace seaweedfs"

# Gerados, não fixados: nenhum aparece em arquivo versionado.
if git -C "$ROOT" grep -q -F -f "$work/patterns" -- .; then
  fail "uma senha de demonstração ou chave S3 aparece no Git"
fi

echo "make credentials mostra 4 usuários com senhas geradas (>= 20 caracteres); git grep não encontra senhas nem chaves S3"
