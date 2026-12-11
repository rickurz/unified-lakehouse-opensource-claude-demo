# Changelog

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/); versões em [SemVer](https://semver.org/lang/pt-BR/). Cada release passa pelos dois gates.

## [Unreleased]

### Adicionado
- F0: estrutura do repositório, `Makefile` (`PROFILE=min|full`, `ENV=dev|prod`), `.mise.toml`, `versions.lock.yaml`, perfis `gitops/profiles/{min,full}.yaml`.
- F0: configuração do Claude Code em `.claude/` (regras, subagents `test-runner`, `k8s-reviewer` e `security-reviewer`, skills `/implement-phase`, `/verify-phase`, `/add-component` e `/demo-scenario`, hooks de guarda, formatação, lint e reinjeção de status) e testes dos hooks.
- F0: pre-commit e CI de lint (`lint.yml`) e do gate mínimo (`gate-min.yml`, ainda vazio).
- F0: ADR 0001 (stack base), README, LICENSE (Apache 2.0), CONTRIBUTING, SECURITY, CODE_OF_CONDUCT, templates de issue e PR, Dependabot.
- F1: cluster Kind (registro local, sem kube-proxy) e stacks OpenTofu `cluster` e `bootstrap` com state criptografado [RNF-06].
- F1: Cilium 1.20.5, cert-manager v1.21.3 com CA de Dev, Argo CD 3.6.6 (cache Valkey, AppProject `lakehouse`) e app-of-apps por perfil com versões do `versions.lock.yaml` [RNF-09].
- F1: Envoy Gateway v1.10.1 e chart `platform-ingress`: Argo CD em `https://argocd.lakehouse.localtest.me` [SEG-13, SEG-14].
- F1: `make up`, `make down`, `make smoke`, testes de integração em `tests/smoke/f1/` e `gate-min` subindo o perfil `min` [RNF-11].
- F1: ADR 0002 (base do cluster e layout GitOps).
- F2: OpenBao 2.7.3 (modo dev) e External Secrets 2.15.0 na stack `bootstrap`; stack `secrets` com KV v2, Kubernetes auth, uma policy por namespace e todas as credenciais geradas; chart `platform-secrets` com um `SecretStore` por namespace [SEG-03, SEG-11].
- F2: PostgreSQL 17.12 com CloudNativePG 1.30.2 (chart `postgres`: bancos e roles de Polaris, Keycloak e Superset, sem superusuário) e SeaweedFS 4.57 (`allInOne`, bucket `lakehouse-dev` versionado, só o Polaris tem chave) com módulo `seaweedfs-storage` na interface do S3 de Prod [cenário 6].
- F2: Keycloak 26.8.2 (chart próprio, imagem oficial) e stack `config`: realm `lakehouse`, grupos `analyst-vendas`, `steward`, `data-eng` e `platform-admin`, claim `groups`, client `argocd`, usuários de demonstração e eventos de auditoria [SEG-01, SEG-17].
- F2: login OIDC no Argo CD com RBAC por grupo e admin local desligado; rewrite do CoreDNS para a URL pública do Gateway dentro do cluster [SEG-02].
- F2: `make credentials` e testes de integração em `tests/smoke/f2/` (External Secrets e isolamento entre namespaces, credenciais fora do Git, Postgres, upload/download no bucket, login OIDC por papel).
- F2: ADR 0003 (identidade, segredos e dados base no Kind).

### Alterado

- Revisão F0–F2: `guard-commands.sh` verifica comandos depois de `&`, dentro de `$(...)`, `` `...` ``, `<(...)`, `bash -c`, `eval`, `if`/`do`/`!` e de wrappers (`timeout`, `xargs`, `env`, `sudo`, `watch`, ...). Também bloqueia flags que trocam o cluster com o contexto do Kind (`kubectl --server/-s/--cluster/--user/--token`, `kubectl config set-*`, `helm --kube-apiserver`, `argocd --server` fora de `*.lakehouse.localtest.me`, `argocd --kube-context` sem `--core`) e push forçado por configuração (`remote.*.push=+...`, `mirror`, `--mirror`). Corpo de heredoc com aspas (`<<'EOF'`) é tratado como texto sem expansão. O harness dos testes passou a enviar quebras de linha escapadas, como o Claude Code faz, e os testes foram de 85 para 142 casos.
- Revisão F0–F2: os namespaces do `platform-secrets` passam para `gitops/values/base` (argocd, keycloak) e `gitops/values/dev` (postgres, seaweedfs). Em Prod, o chart não gera mais ExternalSecrets para namespaces que só existem no Kind.
- Revisão F0–F2: digest do chart OCI do Envoy Gateway reagendado da F2 para a F9 (ADR 0003).

- `platform-ingress`: rotas com `ownRoute` ficam no chart do componente (Keycloak), para não travar as waves do app-of-apps.
- `argocd-server` confia na CA de Dev (`SSL_CERT_DIR` + ConfigMap `lakehouse-dev-ca`) para validar sessões OIDC.
- F2: `make up` aplica `cluster` → `bootstrap` → `secrets` → `config`; o diagnóstico do `gate-min` não coleta logs do OpenBao (modo dev imprime o token raiz).
- F1: perfis usam a chave `enabled` (antes `components`); `guard-commands.sh` resolve variáveis em cadeia, recusa nomes de comando não literais e exige todas as ocorrências de `--context` no Kind.
