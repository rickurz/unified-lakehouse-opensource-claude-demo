#!/usr/bin/env bash
# Validações estáticas que não cabem no pre-commit por arquivo:
#   tofu validate por stack/módulo, trivy config, opa check, helm lint + kubeconform dos charts.
# Cada etapa só roda se houver o que validar, então o alvo é verde desde a F0.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
status=0
step() { printf '\n==> %s\n' "$*"; }

# OpenTofu: cada diretório com .tf é uma stack ou módulo.
mapfile -t tf_dirs < <(git ls-files '*.tf' | sed -e 's#/[^/]*$##' -e t -e 's#.*#.#' | sort -u)
if [ "${#tf_dirs[@]}" -gt 0 ]; then
  for d in "${tf_dirs[@]}"; do
    step "tofu validate: $d"
    (cd "$d" && tofu init -backend=false -input=false -no-color >/dev/null && tofu validate -no-color) || status=1
  done
else
  step "tofu validate: nenhum diretório OpenTofu ainda"
fi

# Misconfigurações de IaC e manifests (bloqueia HIGH e CRITICAL).
step "trivy config"
trivy config --quiet --exit-code 1 --severity HIGH,CRITICAL \
  --skip-dirs .git --skip-dirs node_modules --skip-dirs .venv . || status=1

# Rego: compila e verifica as políticas.
if git ls-files --error-unmatch 'governance/opa/*.rego' >/dev/null 2>&1; then
  step "opa check"
  opa check --strict governance/opa || status=1
else
  step "opa check: nenhuma política Rego ainda"
fi

# Charts próprios: lint e renderização validada pelo kubeconform, com values de dev e prod.
mapfile -t charts < <(git ls-files 'gitops/charts/*/Chart.yaml' | sed -e 's#/[^/]*$##' -e t -e 's#.*#.#')
for c in "${charts[@]}"; do
  step "helm lint: $c"
  helm lint "$c" || status=1
  for env in dev prod; do
    values="gitops/values/$env/$(basename "$c").yaml"
    args=()
    [ -f "$values" ] && args=(-f "$values")
    step "helm template | kubeconform: $c ($env)"
    helm template "$(basename "$c")" "$c" "${args[@]}" | scripts/lint/kubeconform.sh - || status=1
  done
done
[ "${#charts[@]}" -gt 0 ] || step "helm: nenhum chart próprio ainda"

exit "$status"
