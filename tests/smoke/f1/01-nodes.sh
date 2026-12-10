#!/usr/bin/env bash
# F1: o cluster tem a quantidade de nós do perfil, todos Ready, com Cilium no lugar do kube-proxy.
# shellcheck source=tests/smoke/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

workers="$(sed -nE 's/^  workers: ([0-9]+).*/\1/p' "$ROOT/gitops/profiles/${PROFILE:-min}.yaml")"
expected=$((1 + workers))

ready="$(k get nodes -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' | grep -c '^True$' || true)"
[ "$ready" -eq "$expected" ] || fail "esperava $expected nós Ready (perfil ${PROFILE:-min}), encontrei $ready"

k -n kube-system rollout status ds/cilium --timeout=60s >/dev/null || fail "DaemonSet do Cilium não está pronto"

if k -n kube-system get ds kube-proxy >/dev/null 2>&1; then
  fail "kube-proxy existe; o Cilium deveria substituí-lo"
fi

echo "$expected nós Ready; Cilium pronto; sem kube-proxy"
