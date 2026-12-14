#!/usr/bin/env bash
# Testes dos hooks do Claude Code (.claude/hooks). Sem dependências além de bash;
# roda com jq (se instalado) e com o parser de fallback.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
hooks="$root/.claude/hooks"
export CLAUDE_PROJECT_DIR="$root"

pass=0
fail=0

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  # Quebras de linha como \n, igual ao JSON que o Claude Code envia (comandos multilinha).
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

# expect <allow|block> <hook> <json>
expect() {
  local want="$1" hook="$2" json="$3" desc="$4"
  local code
  printf '%s' "$json" | bash "$hooks/$hook" >/dev/null 2>&1
  code=$?
  local got="allow"
  [ "$code" -eq 2 ] && got="block"
  if [ "$code" -ne 0 ] && [ "$code" -ne 2 ]; then got="erro($code)"; fi
  if [ "$got" = "$want" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf '  FALHA [%s, parser=%s] esperado=%s obtido=%s: %s\n' "$hook" "${HOOK_JSON_PARSER:-auto}" "$want" "$got" "$desc"
  fi
}

# cmd <allow|block> <comando> [cwd relativo à raiz]
cmd() {
  local want="$1" command="$2" cwd="${3:-.}"
  local json
  json="{\"session_id\":\"t\",\"cwd\":\"$(json_escape "$root/$cwd")\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$(json_escape "$command")\"}}"
  expect "$want" guard-commands.sh "$json" "$command (cwd=$cwd)"
}

# file <allow|block> <caminho>
file() {
  local want="$1" path="$2"
  local json
  json="{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$(json_escape "$path")\",\"content\":\"x: 1\"}}"
  expect "$want" guard-files.sh "$json" "$path"
}

run_cases() {
  # kubectl / helm / argocd
  cmd allow "kubectl --context kind-lakehouse get pods -A"
  cmd allow "kubectl get pods --context=kind-lakehouse"
  cmd allow "kubectl version --client"
  cmd allow "kubectl config get-contexts"
  cmd block "kubectl get pods"
  cmd block "kubectl --context prod-eks delete ns polaris"
  cmd block "kubectl --context kind-lakehouse-other get pods"
  cmd allow "helm template polaris gitops/charts/polaris-bootstrap"
  cmd allow "helm lint gitops/charts/demo"
  cmd allow "helm upgrade --install x ./c --kube-context kind-lakehouse"
  cmd block "helm upgrade --install x ./c"
  cmd block "helm uninstall polaris --kube-context prod"
  cmd allow "argocd app list --kube-context kind-lakehouse --core"
  cmd allow "argocd app sync platform --server argocd.lakehouse.localtest.me"
  cmd block "argocd app sync platform --server argocd.example.com"
  cmd block "echo ok && kubectl delete ns x"
  cmd block "FOO=bar kubectl get pods"
  cmd allow 'H="/opt/bin/helm.exe"; echo ok'
  cmd allow "K=/usr/local/bin/kubectl"
  # shellcheck disable=SC2016
  cmd block 'K=/usr/local/bin/kubectl; $K get pods --context prod'
  cmd block 'H=/opt/helm; /opt/helm upgrade x ./c'
  # shellcheck disable=SC2016 # variáveis literais: o hook resolve a atribuição feita no mesmo comando
  cmd allow 'H="/opt/bin/helm.exe"; "$H" template x ./chart'
  # shellcheck disable=SC2016
  cmd block 'H=/opt/bin/helm; ${H} upgrade x ./c'
  # shellcheck disable=SC2016
  cmd block '$UNKNOWN delete ns x'
  cmd block "/usr/local/bin/kubectl get pods"
  # Bypasses apontados na revisão de segurança da F1.
  # shellcheck disable=SC2016
  cmd block 'K=kubectl; H=$K; $H delete ns x --context prod'
  # shellcheck disable=SC2016
  cmd block 'K=kube; ${K}ctl delete ns x'
  # shellcheck disable=SC2016
  cmd block 'kube$X delete ns x'
  cmd block '\kubectl delete ns x'
  cmd block "kubectl --context kind-lakehouse --context prod delete ns x"
  cmd block "kubectl --context=kind-lakehouse get pods --context=prod"
  cmd block "helm uninstall x --kube-context kind-lakehouse --kube-context prod"
  cmd allow "kubectl --context kind-lakehouse get pods -n argocd"
  # shellcheck disable=SC2016
  cmd allow '"$S/helm.exe" template x ./chart'
  # shellcheck disable=SC2016
  cmd allow 'K="kubectl"; H=$K; $H get pods --context kind-lakehouse'
  # shellcheck disable=SC2016
  cmd block 'r${M} -rf /'
  # shellcheck disable=SC2016
  cmd block '`which kubectl` delete ns x'
  # shellcheck disable=SC2016
  cmd block 'a${W}s s3 ls'
  # Texto de string multilinha (ex.: script node -e) não é tratado como comando dinâmico.
  # shellcheck disable=SC2016
  cmd allow 'node -e "s+=`
## Seção
`"'
  # shellcheck disable=SC2016
  cmd allow 'node -e "x
foo$bar = 1"'

  # Bypasses apontados na revisão de segurança de F0–F2: separadores, substituições,
  # shells e wrappers.
  cmd block "sleep 0 & aws s3 ls"
  cmd block "sleep 1 &aws s3 ls"
  # shellcheck disable=SC2016
  cmd block 'echo $(aws sts get-caller-identity)'
  # shellcheck disable=SC2016
  cmd block 'echo `aws sts get-caller-identity`'
  # shellcheck disable=SC2016
  cmd block 'diff <(kubectl get ns) a.txt'
  # shellcheck disable=SC2016
  cmd block 'x=$(kubectl --context prod get secrets -A)'
  cmd block 'bash -c "kubectl --context prod delete ns x"'
  cmd block "sh -lc 'aws s3 ls'"
  cmd block 'eval "aws s3 ls"'
  cmd block "timeout 5 kubectl delete ns x"
  cmd block "watch -n 5 'kubectl get pods'"
  cmd block "env -i kubectl delete ns x"
  cmd block "sudo -u root aws s3 ls"
  cmd block "find /tmp -name x | xargs rm -rf"
  cmd block "xargs -I {} kubectl delete ns {}"
  cmd block "if kubectl get ns; then echo ok; fi"
  cmd block "for n in a b; do kubectl delete ns \$n; done"
  cmd block "! kubectl delete ns x"
  cmd block "nice -n 10 git push --force"
  # Sem falso positivo: redirecionamentos, wrappers sem comando vigiado e substituições no Kind.
  cmd allow "make lint 2>&1 | tail -5"
  cmd allow "make test &> .out/test.log"
  cmd allow "timeout 5 kubectl --context kind-lakehouse get pods"
  cmd allow "command -v kubectl"
  cmd allow "env | grep KUBE"
  # shellcheck disable=SC2016
  cmd allow 'n=$(kubectl --context kind-lakehouse get pods -o name | wc -l)'
  cmd allow "bash -c 'kubectl --context kind-lakehouse get ns'"
  cmd allow "bash scripts/cluster/smoke.sh"
  # Crases e $( entre aspas simples não executam (ex.: script do sed com markdown).
  # shellcheck disable=SC2016
  cmd allow "sed -i 's#x#use \`\$values\` e \$(aws)#' docs/a.md"
  # shellcheck disable=SC2016
  cmd block 'echo "`aws s3 ls`"'
  # Heredoc com aspas: o corpo é texto (mensagem de commit), mas "bash <<'EOF'" ainda executa.
  # shellcheck disable=SC2016
  cmd allow "git commit -F - <<'EOF'
fix: verifica depois de \`&\`, dentro de \$(...) e de \`bash -c\`
EOF"
  cmd block "bash <<'EOF'
aws s3 ls
EOF"
  # shellcheck disable=SC2016
  cmd block 'cat <<EOF
$(aws s3 ls)
EOF'
  cmd allow "kubectl --context kind-lakehouse exec -n x pod/y -- curl -s http://svc"
  cmd allow "kubectl --context kind-lakehouse get cm config -o yaml"

  # Flags que trocam o cluster mesmo com o contexto do Kind.
  cmd block "kubectl --context kind-lakehouse --server https://prod.example.com get secrets -A"
  cmd block "kubectl --context kind-lakehouse -s https://prod.example.com get pods"
  cmd block "kubectl --context kind-lakehouse --cluster prod get pods"
  cmd block "kubectl --context kind-lakehouse --token abc get pods"
  cmd block "kubectl config set-cluster kind-lakehouse --server=https://prod --context kind-lakehouse"
  cmd block "kubectl config use-context prod"
  cmd allow "kubectl config current-context"
  cmd block "helm --kube-context kind-lakehouse --kube-apiserver https://prod upgrade x ./c"
  cmd block "argocd app list --kube-context kind-lakehouse --server prod.example.com"
  cmd block "argocd app sync x --server argocd.lakehouse.localtest.me.evil.com"
  cmd block "argocd app list --kube-context kind-lakehouse"
  cmd block "argocd login prod.example.com --sso"
  cmd allow "argocd login argocd.lakehouse.localtest.me --sso"
  cmd allow "argocd app sync x --server https://argocd.lakehouse.localtest.me:8443 --grpc-web"

  # cd - volta ao diretório anterior.
  cmd block "cd infra/envs/dev && cd ../prod/aws && cd - && cd - && tofu apply"
  cmd allow "cd infra/envs/prod/aws && cd ../../dev/cluster && cd - && cd - && tofu apply"

  # tofu
  cmd allow "tofu fmt -check -recursive"
  cmd allow "tofu validate"
  cmd allow "tofu plan" "infra/envs/prod/aws"
  cmd allow "tofu apply -auto-approve" "infra/envs/dev/cluster"
  cmd allow "tofu -chdir=infra/envs/dev/bootstrap apply"
  cmd allow "cd infra/envs/dev/config && tofu apply"
  cmd block "tofu apply" "infra/envs/prod/aws"
  cmd block "tofu -chdir=infra/envs/prod/aws apply"
  cmd block "cd infra/envs/prod/aws && tofu destroy"
  cmd block "terraform apply" "infra/envs/prod/aws"
  cmd block "tofu state rm module.x" "infra/envs/prod/aws"

  # aws
  cmd block "aws s3 ls"
  cmd block "mise exec -- aws sts get-caller-identity"
  cmd block "ls; aws eks list-clusters"
  cmd allow "grep -r aws infra/"
  cmd allow "echo awscli"

  # git push
  cmd allow "git push -u origin fase/F0-repositorio"
  cmd block "git push --force"
  cmd block "git push -f origin main"
  cmd block "git push --force-with-lease origin x"
  cmd block "git push origin +main"
  cmd block "git -C . push --force"
  cmd block "git -c remote.origin.push=+HEAD:refs/heads/main push origin"
  cmd block "git config remote.origin.push +HEAD:refs/heads/main"
  cmd block "git config remote.origin.mirror true"
  cmd block "git push --mirror origin"
  cmd block "git remote add --mirror=push backup https://example.com/x.git"
  cmd allow "git config user.name 'Dev'"
  cmd allow "git push origin HEAD:refs/heads/fix/x"
  cmd allow "git status"

  # rm -rf
  cmd allow "rm -rf .out"
  cmd allow "rm -rf infra/envs/dev/.state"
  cmd allow "rm -f /tmp/arquivo"
  cmd block "rm -rf /"
  cmd block "rm -rf ~"
  cmd block "rm -rf ../outro-projeto"
  cmd block "rm -fr /tmp/x"
  cmd block "rm -r -f /etc"
  cmd block "rm --recursive --force /var"
  cmd block "rm -rf ."
  # shellcheck disable=SC2016 # o $HOME é literal: o hook precisa ver a variável sem expandir
  cmd block 'rm -rf "$HOME"'
  cmd allow "cd gitops && rm -rf charts/demo/charts"
  cmd block "cd .. && rm -rf unified"

  # guard-files
  file allow "$root/infra/modules/kind-cluster/main.tf"
  file allow "$root/.env.example"
  file block "$root/infra/envs/dev/.state/cluster.tfstate"
  file block "$root/terraform.tfstate.backup"
  file block "$root/.env"
  file block "$root/apps/polaris-console/.env.local"
  file block "$root/kubeconfig"
  file block "$root/.out/lakehouse.kubeconfig"
  file block "/home/dev/.kube/config"
}

echo "hooks: parser de fallback (sed)"
HOOK_JSON_PARSER="sed" run_cases
if command -v jq >/dev/null 2>&1; then
  echo "hooks: parser jq"
  HOOK_JSON_PARSER=auto run_cases
else
  echo "hooks: jq ausente, casos com jq pulados"
fi

echo "hooks: $pass ok, $fail falha(s)"
[ "$fail" -eq 0 ]
