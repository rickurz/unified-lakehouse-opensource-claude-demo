#!/usr/bin/env bash
# make down: destrói o cluster, o registro local e o state, sem deixar containers ou volumes órfãos.
set -euo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v docker >/dev/null || die "Docker não encontrado."

if [ -s "$STATE_DIR/passphrase" ] && [ -f "$STATE_DIR/cluster.tfstate" ]; then
  ensure_state_passphrase
  # A stack bootstrap só tem recursos dentro do cluster: apagar o cluster basta.
  # Destruí-la via API seria lento e falharia com o cluster já fora do ar.
  log "stack cluster: destruindo Kind e registro local"
  tofu_stack cluster destroy -auto-approve -var "profile=${PROFILE:-min}" || log "aviso: tofu destroy falhou; limpando direto no Docker"
fi

# Garantia independente do state (ex.: state perdido ou apply interrompido).
if command -v kind >/dev/null && grep -qx "$CLUSTER_NAME" < <(kind get clusters 2>/dev/null); then
  log "removendo cluster Kind $CLUSTER_NAME"
  kind delete cluster --name "$CLUSTER_NAME"
fi
if docker inspect kind-registry >/dev/null 2>&1; then
  log "removendo container kind-registry"
  docker rm -f -v kind-registry >/dev/null
fi

rm -rf "$WORK_DIR" "$STATE_DIR/logs" "$STATE_DIR"/*.tfstate "$STATE_DIR"/*.tfstate.backup

leftovers="$(docker ps -a --filter "label=io.x-k8s.kind.cluster=$CLUSTER_NAME" -q)"
[ -z "$leftovers" ] || die "sobraram containers do Kind: $leftovers"
log "ambiente removido"
