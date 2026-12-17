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
- F3: Apache Polaris 1.9.1 (chart oficial, metadados no Postgres, autenticação `mixed` com tokens do Keycloak e grupos mapeados para principal roles), publicado em `https://polaris.lakehouse.localtest.me` [RF-02, SEG-04].
- F3: credential vending real em Dev: STS do SeaweedFS com role `polaris-catalog-lakehouse` limitada ao prefixo do catálogo, `defaultEffect: Deny` e sessão ≤ 1 h [cenário 6, SEG-09].
- F3: chart `polaris-bootstrap`: Job idempotente (a cada mudança no Git) e CronJob a cada 15 min que reconciliam catálogo `lakehouse`, namespaces `raw`/`bronze`/`silver`/`gold`, principals, principal roles, catalog roles e grants a partir de `governance/polaris/*.yaml`, revogam o que saiu do Git (inclusive grants em tabela e view) e recusam qualquer privilégio além de leitura para humanos em `gold` e no catálogo inteiro; NetworkPolicies do namespace `polaris` e bloqueio dos tokens internos no Gateway pela app `polaris-network` (wave 3) [SEG-03, SEG-05].
- F3: Keycloak com service accounts `svc-pipeline` (único com escrita em `gold`) e `svc-smoke` (testes), client `pyiceberg` (authorization code com PKCE S256), audiência `polaris` e `username` imutável [RF-16, SEG-03].
- F3: testes de integração em `tests/smoke/f3/`: Polaris saudável com governança aplicada, 401 sem token, 404 nos tokens internos, chave de storage só no Polaris; PyIceberg cria, grava, lê e faz time travel com credenciais vendidas, e a credencial é negada fora do prefixo da tabela; analista recebe 403 em `raw` e humanos recebem 403 ao escrever em `gold` [RF-01, RF-09, cenário 6].
- F3: ADR 0004 (catálogo Polaris com STS do SeaweedFS).
- F4: Trino 484 em `https://trino.lakehouse.localtest.me`, com login OIDC, catálogo Iceberg REST do Polaris (service account `svc-trino`, só leitura) e credenciais de storage vendidas por tabela [RF-08, SEG-02, cenário 6].
- F4: chart `trino-access`: regras por grupo geradas de `governance/polaris/*.yaml` (provisórias até o OPA) e auditoria de cada query em JSON, com usuário, tabelas, colunas e resultado [SEG-05, SEG-17].
- F4: Apache Spark Kubernetes Operator 1.1.0 restrito ao namespace `spark`, imagem própria com Spark 4.1.4 e Iceberg 1.12.0 (CVEs críticas da base corrigidas) e job de ingestão de clientes e pedidos como `svc-pipeline` [RF-01, RF-02, SEG-03].
- F4: `make demo` com os cenários 1 (ingestão governada) e 2 (mesma tabela no Trino e no PyIceberg, com time travel), `make reset-data` e testes de integração em `tests/smoke/f4/` [RF-09].
- F4: ADR 0005 (engines Trino e Spark).

### Alterado

- Revisão F0–F2: `guard-commands.sh` verifica comandos depois de `&`, dentro de `$(...)`, `` `...` ``, `<(...)`, `bash -c`, `eval`, `if`/`do`/`!` e de wrappers (`timeout`, `xargs`, `env`, `sudo`, `watch`, ...). Também bloqueia flags que trocam o cluster com o contexto do Kind (`kubectl --server/-s/--cluster/--user/--token`, `kubectl config set-*`, `helm --kube-apiserver`, `argocd --server` fora de `*.lakehouse.localtest.me`, `argocd --kube-context` sem `--core`) e push forçado por configuração (`remote.*.push=+...`, `mirror`, `--mirror`). Corpo de heredoc com aspas (`<<'EOF'`) é tratado como texto sem expansão. O harness dos testes passou a enviar quebras de linha escapadas, como o Claude Code faz, e os testes foram de 85 para 142 casos.
- Revisão F0–F2: os namespaces do `platform-secrets` passam para `gitops/values/base` (argocd, keycloak) e `gitops/values/dev` (postgres, seaweedfs). Em Prod, o chart não gera mais ExternalSecrets para namespaces que só existem no Kind.
- Revisão F0–F2: digest do chart OCI do Envoy Gateway reagendado da F2 para a F9 (ADR 0003).

- `gate-min` mostra no log o tamanho das imagens por nó e falha se a soma passar de 10 GB [RNF-11].
- F4: `make up` tenta de novo quando o download da imagem do Kind falha.
- F4: `make up` aplica a stack `config` assim que o Keycloak responde, antes de esperar as demais apps. Todo client do Keycloak declara audiência. O `data-eng` deixa de ver logs de pod no Argo CD (`role:viewer`). `platform-ingress` gera também um truststore Java com a CA de Dev. `scripts/images/build.sh` passa a montar, varrer e publicar as imagens próprias.
- F3: Dev deixa de usar `stsUnavailable: true` (ADR 0004 revoga o item 4 da ADR 0001). O app-of-apps aceita `extraValueFiles` e resolve charts locais a partir da raiz do repositório; `platform-secrets` aceita `extraSecrets`; o chart `postgres` cria schemas; o `platform-ingress` distribui a CA de Dev (`lakehouse-dev-ca-bundle`) aos namespaces que validam o Keycloak.
- `platform-ingress`: rotas com `ownRoute` ficam no chart do componente (Keycloak), para não travar as waves do app-of-apps.
- `argocd-server` confia na CA de Dev (`SSL_CERT_DIR` + ConfigMap `lakehouse-dev-ca`) para validar sessões OIDC.
- F2: `make up` aplica `cluster` → `bootstrap` → `secrets` → `config`; o diagnóstico do `gate-min` não coleta logs do OpenBao (modo dev imprime o token raiz).
- F1: perfis usam a chave `enabled` (antes `components`); `guard-commands.sh` resolve variáveis em cadeia, recusa nomes de comando não literais e exige todas as ocorrências de `--context` no Kind.
