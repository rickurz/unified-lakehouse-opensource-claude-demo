{{- define "spark-jobs.labels" -}}
app.kubernetes.io/name: spark-jobs
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: lakehouse
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/* Pod do driver e do executor: PSS restricted, raiz só leitura. Entrada: dict "root" $ "role". */}}
{{- define "spark-jobs.podTemplate" -}}
{{- $job := .root.Values.job -}}
metadata:
  labels:
    app.kubernetes.io/part-of: lakehouse
spec:
  # Só o driver fala com a API do Kubernetes (cria os executors).
  automountServiceAccountToken: {{ eq .role "driver" }}
  enableServiceLinks: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 185
    runAsGroup: 185
    fsGroup: 185
    seccompProfile: { type: RuntimeDefault }
  containers:
    - name: {{ printf "spark-kubernetes-%s" .role }}
      {{- if eq .role "driver" }}
      env:
        - name: CLIENT_ID
          valueFrom: { secretKeyRef: { name: {{ $job.credentialsSecret }}, key: clientId } }
        - name: CLIENT_SECRET
          valueFrom: { secretKeyRef: { name: {{ $job.credentialsSecret }}, key: clientSecret } }
      {{- end }}
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
      volumeMounts:
        - { name: tmp, mountPath: /tmp }
        - { name: work, mountPath: /opt/spark/work-dir }
        {{- if $job.trustStore.secret }}
        - { name: ca, mountPath: /etc/lakehouse-ca, readOnly: true }
        {{- end }}
  volumes:
    - { name: tmp, emptyDir: { sizeLimit: 512Mi } }
    - { name: work, emptyDir: { sizeLimit: 512Mi } }
    {{- if $job.trustStore.secret }}
    - name: ca
      secret:
        secretName: {{ $job.trustStore.secret }}
        items: [{ key: {{ $job.trustStore.key }}, path: truststore.p12 }]
    {{- end }}
{{- end }}
