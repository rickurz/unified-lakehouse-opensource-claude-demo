{{- define "polaris-bootstrap.labels" -}}
app.kubernetes.io/name: polaris-bootstrap
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: lakehouse
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/* Configuração lida pelo job: estado desejado (governance) + storage do ambiente. */}}
{{- define "polaris-bootstrap.config" -}}
{{- dict "governance" .Values.governance "storage" .Values.storage | toPrettyJson }}
{{- end }}

{{/* Hash da configuração e do script: um Job novo a cada mudança (Jobs são imutáveis). */}}
{{- define "polaris-bootstrap.hash" -}}
{{- printf "%s%s" (include "polaris-bootstrap.config" .) (.Files.Get "files/apply_governance.py") | sha256sum | trunc 10 }}
{{- end }}

{{/* Pod do Job e do CronJob de governança (PSS restricted, sem token de ServiceAccount). */}}
{{- define "polaris-bootstrap.podTemplate" -}}
metadata:
  labels:
    {{- include "polaris-bootstrap.labels" . | nindent 4 }}
    app.kubernetes.io/component: {{ .component | default "governance" }}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  enableServiceLinks: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    runAsGroup: 65534
    seccompProfile: { type: RuntimeDefault }
  containers:
    - name: apply
      image: {{ .Values.image | quote }}
      imagePullPolicy: IfNotPresent
      command: ["python", "-I", "-B", "/app/apply_governance.py", "--config", "/app/governance.json"]
      env:
        - { name: POLARIS_URL, value: {{ .Values.polaris.url | quote }} }
        - { name: POLARIS_REALM, value: {{ .Values.polaris.realm | quote }} }
        - { name: POLARIS_WAIT_SECONDS, value: {{ .Values.polaris.waitSeconds | quote }} }
        - name: POLARIS_CLIENT_ID
          valueFrom: { secretKeyRef: { name: {{ .Values.polaris.rootSecret }}, key: clientId } }
        - name: POLARIS_CLIENT_SECRET
          valueFrom: { secretKeyRef: { name: {{ .Values.polaris.rootSecret }}, key: clientSecret } }
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
      resources:
        {{- toYaml .Values.job.resources | nindent 8 }}
      volumeMounts:
        - { name: app, mountPath: /app, readOnly: true }
  volumes:
    - name: app
      configMap:
        name: polaris-governance
{{- end }}
