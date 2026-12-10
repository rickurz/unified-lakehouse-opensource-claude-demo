{{- define "platform-ingress.labels" -}}
app.kubernetes.io/name: platform-ingress
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: lakehouse
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/* Seletor dos pods do Envoy criados pelo Envoy Gateway para este Gateway. */}}
{{- define "platform-ingress.proxySelector" -}}
app.kubernetes.io/component: proxy
app.kubernetes.io/managed-by: envoy-gateway
gateway.envoyproxy.io/owning-gateway-name: {{ .Values.gateway.name }}
gateway.envoyproxy.io/owning-gateway-namespace: {{ .Release.Namespace }}
{{- end }}
