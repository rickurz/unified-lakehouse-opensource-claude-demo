{{- define "postgres.labels" -}}
app.kubernetes.io/name: postgres
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: lakehouse
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/* Namespaces clientes (sem repetição) de todos os bancos, como lista JSON. */}}
{{- define "postgres.clientNamespaces" -}}
{{- $all := list }}
{{- range .Values.databases }}{{ $all = concat $all .clients }}{{ end }}
{{- if not $all }}{{ fail "databases precisa de ao menos um cliente" }}{{ end }}
{{- $all | uniq | sortAlpha | toJson }}
{{- end }}
