#!/usr/bin/env bash
# Procura segredos nos arquivos recebidos (pre-commit) ou no repositório inteiro (sem argumentos).
set -euo pipefail

if [ "$#" -eq 0 ]; then
  exec gitleaks git --redact --no-banner --exit-code 1 .
fi

status=0
for f in "$@"; do
  [ -f "$f" ] || continue
  gitleaks dir --redact --no-banner --log-level error --exit-code 1 "$f" || status=1
done
exit "$status"
