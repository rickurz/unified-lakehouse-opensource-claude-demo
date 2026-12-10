#!/usr/bin/env bash
# Roda tflint em cada diretório OpenTofu afetado (ou em todos, sem argumentos).
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
config="$root/.tflint.hcl"

if [ "$#" -eq 0 ]; then
  mapfile -t dirs < <(git ls-files '*.tf' | sed -e 's#/[^/]*$##' -e t -e 's#.*#.#' | sort -u)
else
  mapfile -t dirs < <(printf '%s\n' "$@" | sed -e 's#/[^/]*$##' -e t -e 's#.*#.#' | sort -u)
fi

status=0
for d in "${dirs[@]}"; do
  [ -n "$d" ] || continue
  echo "tflint: $d"
  tflint --config "$config" --chdir "$d" || status=1
done
exit "$status"
