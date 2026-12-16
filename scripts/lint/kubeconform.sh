#!/usr/bin/env bash
# Valida manifests Kubernetes contra os schemas da versão do cluster.
# CRDs (Argo CD, Kyverno, cert-manager, ...) vêm do catálogo da Datree.
# O SparkApplication não está no catálogo: só a renderização é conferida.
# Uso: kubeconform.sh [arquivos...]   ou   helm template ... | kubeconform.sh -
set -euo pipefail

k8s_version="${KUBERNETES_VERSION:-1.35.0}"

exec kubeconform \
  -strict \
  -summary \
  -skip SparkApplication \
  -kubernetes-version "$k8s_version" \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
  "$@"
