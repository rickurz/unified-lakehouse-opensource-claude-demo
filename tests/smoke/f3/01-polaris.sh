#!/usr/bin/env bash
# F3: Polaris no ar com a governança aplicada; autentica pelo Keycloak (SEG-04) e recusa chamada
# sem token; chave de storage só no Polaris e no SeaweedFS (cenário 6).
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

[ -s "$CA_FILE" ] || fail "CA de Dev não exportada em $CA_FILE"
SMOKE_WORK="$(mktemp -d)"
trap 'rm -rf "$SMOKE_WORK"' EXIT

for app in polaris-network polaris polaris-bootstrap; do
  st="$(k -n argocd get application "$app" -o jsonpath='{.status.sync.status}/{.status.health.status}')"
  [ "$st" = "Synced/Healthy" ] || fail "app $app em $st"
done

ok="$(k -n polaris get jobs -l app.kubernetes.io/component=governance -o jsonpath='{.items[*].status.succeeded}')"
grep -q -e 1 <<<"$ok" || fail "o job de governança (polaris-bootstrap) não concluiu"

# Sem token: 401.
code="$(curl -sS --cacert "$CA_FILE" --max-time 20 -o /dev/null -w '%{http_code}' "$(url_for polaris)/api/catalog/v1/config?warehouse=lakehouse")"
[ "$code" = "401" ] || fail "chamada sem token deveria dar 401, deu $code"

# Tokens internos do Polaris não são publicados: o Gateway responde 404 (só o job os usa, por dentro).
code="$(curl -sS --cacert "$CA_FILE" --max-time 20 -o /dev/null -w '%{http_code}' \
  --data grant_type=client_credentials "$(url_for polaris)/api/catalog/v1/oauth/tokens")"
[ "$code" = "404" ] || fail "endpoint de tokens internos do Polaris publicado no Gateway (HTTP $code)"

# Com o token do svc-smoke (Keycloak, aud=polaris): 200. O realm do Keycloak nasce depois do
# Polaris (stack config), então espera o cliente OIDC do Polaris inicializar.
client_token svc-smoke smoke-tests smoke-svc-smoke
for i in $(seq 1 24); do
  code="$(polaris_call svc-smoke GET "/api/catalog/v1/config?warehouse=lakehouse")"
  [ "$code" = "200" ] && break
  [ "$i" -lt 24 ] || {
    k -n polaris logs deploy/polaris --tail=40 2>/dev/null | grep -i -e oidc -e WARN -e ERROR | cut -c1-300 >&2 || true
    fail "Polaris não aceitou o token do Keycloak (HTTP $code): $(head -c 300 "$SMOKE_WORK/last.json")"
  }
  sleep 5
done

# Cenário 6: chaves S3 materializadas só nos namespaces do Polaris e do SeaweedFS (nomes das chaves
# dos Secrets; os valores não são lidos).
# shellcheck disable=SC2016 # go-template do kubectl, não expansão do shell
keys="$(k get secrets -A -o go-template='{{range .items}}{{$ns := .metadata.namespace}}{{range $k, $v := .data}}{{$ns}} {{$k}}{{"\n"}}{{end}}{{end}}')"
leaks="$(awk 'tolower($2) ~ /(aws_?access_?key|accesskeyid|secret_?access_?key|secretaccesskey)/ && $1 != "polaris" && $1 != "seaweedfs"' <<<"$keys")"
[ -z "$leaks" ] || fail "chave de storage fora do Polaris/SeaweedFS: $leaks"
# Lista de permitidos pela origem: só estes ExternalSecrets leem caminhos seaweedfs/* do OpenBao,
# qualquer que seja o nome da chave no Secret gerado.
# shellcheck disable=SC2016 # go-template do kubectl, não expansão do shell
refs="$(k get externalsecrets.external-secrets.io -A -o go-template='{{range .items}}{{$id := printf "%s/%s" .metadata.namespace .metadata.name}}{{range .spec.data}}{{$id}} {{.remoteRef.key}}{{"\n"}}{{end}}{{end}}')"
unexpected="$(awk '$2 ~ /^seaweedfs\// && $1 !~ /^seaweedfs\// && $1 != "polaris/polaris-storage"' <<<"$refs" | sort -u)"
[ -z "$unexpected" ] || fail "ExternalSecret fora da lista de permitidos lê credencial do storage: $unexpected"

echo "Polaris Synced/Healthy, governança aplicada; 401 sem token, 404 nos tokens internos, 200 com token do Keycloak; chave S3 só no Polaris"
