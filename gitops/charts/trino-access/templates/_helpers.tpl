{{- define "trino-access.labels" -}}
app.kubernetes.io/name: trino-access
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: lakehouse
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/*
Namespaces que uma principal role lê no Polaris (têm o privilégio readPrivilege), em JSON.
Entrada: dict "root" $ "role" <principal role>.
*/}}
{{- define "trino-access.readable" -}}
{{- $root := .root -}}
{{- $gov := $root.Values.governance -}}
{{- $readable := list -}}
{{- range $crole := (index $gov.assignments .role | default list) -}}
{{-   range $grant := (index $gov.catalogRoles $crole | default list) -}}
{{-     if has $root.Values.readPrivilege (index $gov.privilegeSets $grant.set | default list) -}}
{{-       if eq ($grant.scope | default "") "catalog" -}}
{{-         $readable = concat $readable $gov.catalog.namespaces -}}
{{-       else -}}
{{-         $readable = append $readable $grant.namespace -}}
{{-       end -}}
{{-     end -}}
{{-   end -}}
{{- end -}}
{{- dict "namespaces" ($readable | uniq | sortAlpha) | toJson -}}
{{- end }}

{{/*
Regras de acesso do Trino (file-based access control). Para cada grupo humano: SELECT nos
namespaces que ele lê no Polaris E que o svc-trino também lê. Tudo que não casa é negado; nenhuma
regra dá escrita, DDL, função de catálogo, procedure ou impersonação (negada por omissão).
*/}}
{{- define "trino-access.rules" -}}
{{- $root := . -}}
{{- $gov := .Values.governance -}}
{{- $catalog := .Values.trinoCatalog -}}
{{- $ceiling := (include "trino-access.readable" (dict "root" . "role" .Values.enginePrincipalRole) | fromJson).namespaces -}}
{{- if not $ceiling -}}{{ fail (printf "%s não lê nenhum namespace em governance/polaris/grants.yaml" .Values.enginePrincipalRole) }}{{- end -}}
{{- $catalogs := list -}}
{{- $tables := list -}}
{{- $humans := list -}}
{{- range $role := sortAlpha $gov.principalRoles -}}
{{-   if not (hasPrefix "svc-" $role) -}}
{{-     $humans = append $humans $role -}}
{{-     $allowed := list -}}
{{-     range (include "trino-access.readable" (dict "root" $root "role" $role) | fromJson).namespaces -}}
{{-       if has . $ceiling -}}{{- $allowed = append $allowed . -}}{{- end -}}
{{-     end -}}
{{-     if $allowed -}}
{{-       $catalogs = append $catalogs (dict "group" $role "catalog" $catalog "allow" "read-only") -}}
{{-       $tables = append $tables (dict "group" $role "catalog" $catalog "schema" (join "|" $allowed) "privileges" (list "SELECT")) -}}
{{-     end -}}
{{-   end -}}
{{- end -}}
{{- $anyHuman := join "|" $humans -}}
{{- $admins := join "|" .Values.adminGroups -}}
{{- /* system.jdbc e system.metadata: metadados usados por clientes JDBC, filtrados pelas regras. */ -}}
{{- $catalogs = append $catalogs (dict "group" $anyHuman "catalog" "system" "allow" "read-only") -}}
{{- $tables = append $tables (dict "group" $anyHuman "catalog" "system" "schema" "jdbc|metadata" "privileges" (list "SELECT")) -}}
{{- $tables = append $tables (dict "group" $admins "catalog" "system" "schema" "runtime" "privileges" (list "SELECT")) -}}
{{- $queries := list (dict "group" $admins "allow" (list "execute" "kill" "view")) (dict "group" $anyHuman "allow" (list "execute")) -}}
{{- /* system_information não aceita group no Trino 484: lista os usuários dos grupos. */ -}}
{{- $adminUsers := list -}}
{{- range $user, $roles := $gov.principals -}}
{{-   range $roles -}}
{{-     if has . $root.Values.adminGroups -}}{{- $adminUsers = append $adminUsers (regexQuoteMeta $user) -}}{{- end -}}
{{-   end -}}
{{- end -}}
{{- $info := list (dict "user" ($adminUsers | uniq | sortAlpha | join "|") "allow" (list "read")) -}}
{{- dict "catalogs" $catalogs "schemas" (list (dict "owner" false)) "tables" $tables "queries" $queries "system_information" $info | toPrettyJson -}}
{{- end }}

{{/* Mapa de grupos do Trino (grupo:usuário,usuário), dos principals humanos do Polaris. */}}
{{- define "trino-access.groups" -}}
{{- $members := dict -}}
{{- range $user, $roles := .Values.governance.principals -}}
{{-   range $role := $roles -}}
{{-     if not (hasPrefix "svc-" $role) -}}
{{-       $_ := set $members $role (append (index $members $role | default list) $user) -}}
{{-     end -}}
{{-   end -}}
{{- end -}}
{{- range $role := keys $members | sortAlpha }}
{{ $role }}:{{ index $members $role | sortAlpha | join "," }}
{{- end }}
{{- end }}
