#!/usr/bin/env bash
# Testes de unidade (sem cluster). Cada etapa só roda se houver testes daquele tipo.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
status=0
step() { printf '\n==> %s\n' "$*"; }

# Hooks do Claude Code: as regras determinísticas também precisam de teste.
step "hooks do Claude Code"
tests/hooks/run.sh || status=1

# tofu test em cada módulo/stack com arquivos *.tftest.hcl.
mapfile -t tf_test_dirs < <(git ls-files '*.tftest.hcl' | sed -e 's#/[^/]*$##' -e t -e 's#.*#.#' | sed 's#/tests$##' | sort -u)
for d in "${tf_test_dirs[@]}"; do
  step "tofu test: $d"
  (cd "$d" && tofu init -backend=false -input=false -no-color >/dev/null && tofu test -no-color) || status=1
done

# Políticas Rego.
if git ls-files --error-unmatch 'governance/opa/*_test.rego' >/dev/null 2>&1; then
  step "opa test"
  opa test --verbose governance/opa || status=1
fi

# Políticas Kyverno.
if git ls-files --error-unmatch 'governance/kyverno/*kyverno-test.yaml' >/dev/null 2>&1; then
  step "kyverno test"
  kyverno test governance/kyverno || status=1
fi

# Charts com testes helm-unittest (binário standalone `untt`, instalado por
# scripts/tools/install-helm-unittest.sh em .tools/bin).
export PATH="$PWD/.tools/bin:$PATH"
mapfile -t chart_tests < <(git ls-files '*/tests/*_test.yaml' | sed -e 's#/tests/[^/]*$##' | sort -u)
for c in "${chart_tests[@]}"; do
  [ -f "$c/Chart.yaml" ] || continue
  if ! command -v untt >/dev/null 2>&1; then
    echo "helm-unittest ausente: rode scripts/tools/install-helm-unittest.sh (ou make tools)" >&2
    status=1
    break
  fi
  step "helm unittest: $c"
  untt "$c" || status=1
done

# Projetos Python com pyproject.toml (polaris-console, geradores, sincronização de tags).
mapfile -t py_projects < <(git ls-files '*pyproject.toml' | sed -e 's#/[^/]*$##' -e t -e 's#.*#.#' | sort -u)
for p in "${py_projects[@]}"; do
  if [ -d "$p/tests" ]; then
    step "pytest: $p"
    (cd "$p" && uv run --frozen pytest -q) || status=1
  fi
done

exit "$status"
