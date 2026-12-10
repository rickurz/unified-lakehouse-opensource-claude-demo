#!/usr/bin/env bash
# Verifica a formatação OpenTofu dos arquivos recebidos (ou de todo o repositório).
set -euo pipefail

if [ "$#" -eq 0 ]; then
  exec tofu fmt -check -diff -recursive .
fi

status=0
for f in "$@"; do
  tofu fmt -check -diff "$f" || status=1
done
exit "$status"
