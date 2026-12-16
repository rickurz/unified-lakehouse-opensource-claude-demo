#!/usr/bin/env bash
# make up: cria o Kind, aplica as stacks cluster, bootstrap, secrets e config, espera o Argo CD e roda o smoke.
# Variáveis: PROFILE (min|full), GIT_REPO_URL e GIT_REVISION (padrão: origin e HEAD publicado).
set -euo pipefail

# shellcheck source=scripts/cluster/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PROFILE="${PROFILE:-min}"
started=$(date +%s)

command -v docker >/dev/null || die "Docker não encontrado."
docker info >/dev/null 2>&1 || die "O daemon do Docker não está rodando."
# O emissor OIDC (KC_HOSTNAME, em gitops/) é a URL pública sem porta: o SSO só funciona na 443.
[ "$HTTPS_PORT" = "443" ] || log "aviso: HTTPS_PORT=$HTTPS_PORT; o login OIDC (Keycloak) exige a porta 443 no host."
for t in tofu kubectl kind curl; do
  command -v "$t" >/dev/null || die "$t não encontrado: rode 'make tools' (mise)."
done

# O Argo CD sincroniza do Git: o commit precisa estar publicado no remoto.
if [ -z "${GIT_REPO_URL:-}" ]; then
  GIT_REPO_URL="$(git -C "$ROOT" remote get-url origin)"
  GIT_REPO_URL="${GIT_REPO_URL/git@github.com:/https://github.com/}"
fi
# Nunca leve credencial embutida (https://user:token@...) para logs, Applications ou state.
GIT_REPO_URL="$(printf '%s' "$GIT_REPO_URL" | sed -E 's#^(https?://)[^/@]+@#\1#')"
case "$GIT_REPO_URL" in
  https://*) ;;
  *) die "GIT_REPO_URL precisa ser HTTPS público (o Argo CD lê o repositório sem credencial): $GIT_REPO_URL" ;;
esac
if [ -z "${GIT_REVISION:-}" ]; then
  GIT_REVISION="$(git -C "$ROOT" rev-parse HEAD)"
  if ! grep -q . < <(git -C "$ROOT" branch -r --contains "$GIT_REVISION" 2>/dev/null); then
    die "O commit $GIT_REVISION não está publicado no remoto. O Argo CD lê do Git: faça push antes do make up (ou defina GIT_REVISION)."
  fi
  if [ -n "$(git -C "$ROOT" status --porcelain -- gitops versions.lock.yaml)" ]; then
    log "aviso: há mudanças locais em gitops/ ou versions.lock.yaml que o Argo CD não vai ver (ele lê o commit $GIT_REVISION)."
  fi
fi

ensure_state_passphrase
mkdir -p "$WORK_DIR"

log "perfil=$PROFILE commit=$GIT_REVISION repo=$GIT_REPO_URL"

# O kind baixa a imagem do nó uma única vez: uma falha passageira do Docker Hub derrubaria a subida.
node_image="$(lock_image docker.io/kindest/node)"
if ! docker image inspect "$node_image" >/dev/null 2>&1; then
  for attempt in 1 2 3 4 5; do
    docker pull -q "$node_image" >/dev/null && break
    [ "$attempt" -lt 5 ] || die "não consegui baixar $node_image"
    log "download da imagem do Kind falhou (tentativa $attempt de 5); nova tentativa em $((attempt * 15))s"
    sleep $((attempt * 15))
  done
fi

log "stack cluster: Kind + registro local"
tofu_stack cluster apply -auto-approve \
  -var "profile=$PROFILE" \
  -var "http_host_port=$HTTP_PORT" \
  -var "https_host_port=$HTTPS_PORT"

# Sub-rede dos nós: base das NetworkPolicies do apiserver (sem 0.0.0.0/0).
NODE_CIDR="$(cd "$ROOT/infra/envs/dev/cluster" && tofu output -raw -no-color node_cidr)"
[ -n "$NODE_CIDR" ] || die "não consegui ler a sub-rede dos nós (output node_cidr da stack cluster)."
log "sub-rede dos nós: $NODE_CIDR"

log "stack bootstrap: Cilium, namespaces base, cert-manager, Argo CD e app raiz"
tofu_stack bootstrap apply -auto-approve \
  -var "node_cidr=$NODE_CIDR" \
  -var "kubeconfig_path=$KUBECONFIG_FILE" \
  -var "kube_context=$KUBE_CONTEXT" \
  -var "profile=$PROFILE" \
  -var "git_repo_url=$GIT_REPO_URL" \
  -var "git_revision=$GIT_REVISION" \
  -var "base_domain=$BASE_DOMAIN"

log "aguardando nós Ready"
k wait --for=condition=Ready nodes --all --timeout=300s >/dev/null

# Segredos antes das apps de dados: o Keycloak e o Postgres só sobem depois que os
# ExternalSecrets encontram as senhas no OpenBao (ADR 0003).
trap openbao_forward_stop EXIT
openbao_forward_start
log "stack secrets: OpenBao (KV, Kubernetes auth, policies) e credenciais geradas"
tofu_stack secrets apply -auto-approve \
  -var "kubeconfig_path=$KUBECONFIG_FILE" \
  -var "kube_context=$KUBE_CONTEXT" \
  -var "openbao_addr=$OPENBAO_ADDR"

# O Trino lê as chaves do realm na subida e só fica Healthy depois da stack config (ADR 0005): aqui
# espera só o que ela usa (Keycloak, rota pública e segredos); as demais apps, depois dela.
"$ROOT/scripts/cluster/wait-argocd.sh" platform-ingress platform-secrets keycloak

# CA de Dev para clientes no host (curl, navegador, provider do Keycloak).
k -n cert-manager get secret lakehouse-dev-ca -o jsonpath='{.data.ca\.crt}' | base64 -d >"$CA_FILE"

log "stack config: realm lakehouse, grupos, clients OIDC, usuários de demonstração e SSO do Argo CD"
tofu_stack config apply -auto-approve \
  -var "kubeconfig_path=$KUBECONFIG_FILE" \
  -var "kube_context=$KUBE_CONTEXT" \
  -var "openbao_addr=$OPENBAO_ADDR" \
  -var "base_domain=$BASE_DOMAIN" \
  -var "ca_cert_path=$CA_FILE"
openbao_forward_stop
# A stack config reinicia o argocd-server quando a CA de Dev entra no trust store dele.
log "aguardando o argocd-server com a CA de Dev"
k -n argocd rollout status deploy/argocd-server --timeout=300s >/dev/null

"$ROOT/scripts/cluster/wait-argocd.sh"

elapsed=$(($(date +%s) - started))
log "cluster pronto em $((elapsed / 60))m$((elapsed % 60))s"
printf '%s\n' "$elapsed" >"$WORK_DIR/up-seconds"

"$ROOT/scripts/cluster/smoke.sh"

cat <<EOF

Argo CD:   $(service_url argocd) (login pelo Keycloak)
Trino:     $(service_url trino) (login pelo Keycloak)
Keycloak:  $(service_url keycloak)/realms/lakehouse/account
CA de Dev: $CA_FILE (confie nela no navegador ou use curl --cacert)
kubectl:   kubectl --kubeconfig $KUBECONFIG_FILE --context $KUBE_CONTEXT get pods -A
Cenários:  make demo
Usuários e senhas de demonstração: make credentials
EOF
