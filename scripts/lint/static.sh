#!/usr/bin/env bash
# Validações estáticas que não cabem no pre-commit por arquivo:
#   tofu validate por stack/módulo, trivy config, opa check, helm lint + kubeconform dos charts.
# Cada etapa só roda se houver o que validar, então o alvo é verde desde a F0.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
status=0
step() { printf '\n==> %s\n' "$*"; }

# OpenTofu: cada diretório com .tf é uma stack ou módulo. As stacks criptografam o state
# com uma passphrase (variável); para validar basta um valor descartável.
export TF_VAR_state_passphrase="${TF_VAR_state_passphrase:-lint-$(date +%s)-$$-validate}"
mapfile -t tf_dirs < <(git ls-files "*.tf" | sed -e "s#/[^/]*\$##" -e t -e "s#.*#.#" | sort -u)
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

# Charts próprios (gitops/ e charts embutidos em módulos): helm lint e renderização validada
# pelo kubeconform com os values de base + dev e de base + prod. Values obrigatórios só para
# renderizar (ex.: imagem vinda do versions.lock.yaml) ficam em <chart>/ci/lint-values.yaml.
lock_args=(-f versions.lock.yaml)
mapfile -t charts < <(git ls-files "gitops/*Chart.yaml" "infra/modules/*/charts/*/Chart.yaml" | sed -e "s#/[^/]*\$##" | sort -u)
for c in "${charts[@]}"; do
  name="$(basename "$c")"
  ci=()
  [ -f "$c/ci/lint-values.yaml" ] && ci=(-f "$c/ci/lint-values.yaml")
  step "helm lint: $c"
  helm lint "$c" "${ci[@]}" || status=1

  if [ "$c" = "gitops/apps" ]; then
    # O app-of-apps é renderizado por perfil, com o lock como values (igual à Application raiz).
    for profile in gitops/profiles/*.yaml; do
      step "helm template | kubeconform: $c ($(basename "$profile" .yaml))"
      helm template "$name" "$c" -n argocd "${ci[@]}" -f "$profile" "${lock_args[@]}" | scripts/lint/kubeconform.sh - || status=1
    done
    continue
  fi

  for env in dev prod; do
    args=()
    for f in "gitops/values/base/$name.yaml" "gitops/values/$env/$name.yaml"; do
      [ -f "$f" ] && args+=(-f "$f")
    done
    step "helm template | kubeconform: $c ($env)"
    helm template "$name" "$c" "${ci[@]}" "${args[@]}" | scripts/lint/kubeconform.sh - || status=1
  done
done
[ "${#charts[@]}" -gt 0 ] || step "helm: nenhum chart próprio ainda"

# Charts oficiais das engines com os values do repositório (dev e prod). Chart e versão do lock.
for name in trino spark-kubernetes-operator; do
  chart="$(awk -v n="  $name:" '$0 == n { hit = 1; next } hit && /^  [a-z]/ { exit } hit' versions.lock.yaml)"
  repo="$(grep -o -e 'https://[^"]*' <<<"$chart" | head -n 1)"
  version="$(grep -o -e 'version: "[^"]*"' <<<"$chart" | head -n 1 | cut -d '"' -f 2)"
  for env in dev prod; do
    args=()
    for f in "gitops/values/base/$name.yaml" "gitops/values/$env/$name.yaml"; do
      [ -f "$f" ] && args+=(-f "$f")
    done
    step "helm template | kubeconform: $name $version ($env)"
    helm template "$name" "$name" --repo "$repo" --version "$version" -n "$name" "${args[@]}" | scripts/lint/kubeconform.sh - || status=1
  done
done

exit "$status"
