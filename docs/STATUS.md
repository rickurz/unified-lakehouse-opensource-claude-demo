# Status da implementação

Atualizado pelo `/verify-phase` ao fim de cada fase. Plano completo em [`docs/PRD.md`](PRD.md), seção "Plano de implementação e gates".

## Fases

| Fase | Foco | Estado |
| --- | --- | --- |
| F0 | Repositório e tooling | concluída (PR #1, `e739cac`) |
| F1 | Cluster e base | concluída (PR #2, `3ea0c74`) |
| F2 | Identidade e dados base | concluída (PR #3, `4c90c67`) |
| F3 | Catálogo Apache Polaris | concluída (PR #5, `4bfe858`) |
| F4 | Engines | concluída (PR #6) |
| F5 | Governança essencial (gate mínimo) | não iniciada |
| F6 | Pipelines | não iniciada |
| F7 | Metadados e linhagem | não iniciada |
| F8 | Operação | não iniciada |
| F9 | Hardening e referência AWS (gate completo) | não iniciada |

## F0 · Repositório e tooling

Branch: `fase/F0-repositorio`

### Entregas
- [x] Estrutura de diretórios do PRD, com `.gitkeep` nas pastas ainda vazias
- [x] `Makefile` com `PROFILE` e `ENV`; alvos de fases futuras falham com mensagem clara indicando a fase
- [x] `.mise.toml` com ferramentas em versões exatas; `versions.lock.yaml` com pisos do PRD e fase de cada componente
- [x] `CLAUDE.md` e `.claude/` (settings, rules, agents, skills, hooks)
- [x] `docs/adr/0001-stack.md` e template de ADR
- [x] Pre-commit: `tofu fmt`, `tflint`, `gitleaks`, `yamllint`, `kubeconform`, `opa fmt`, `shellcheck`, `ruff`, `prettier`
- [x] CI: `lint.yml` (`make lint` + `make test`) e `gate-min.yml` (ainda vazio)
- [x] Arquivos de publicação: README, LICENSE, CONTRIBUTING, SECURITY, CODE_OF_CONDUCT, templates de issue e PR, Dependabot
- [x] Testes dos hooks do Claude Code (`tests/hooks/run.sh`, 63 casos × 2 parsers)

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| `make lint` passa | verde | Job `lint` do PR #1, commit `01144ae` ([run 48587824889](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/48587824889)): pre-commit todo verde, `static.sh` (trivy config) limpo, 2026-12-10. A 1ª execução falhou no shellcheck e foi corrigida no mesmo PR |
| CI roda em PR | verde | `lint` e `gate-min` rodaram no PR #1 e passaram (`gate-min` ainda vazio até a F1) |
| Hooks bloqueiam o proibido | verde | `make test` no CI: 126 ok, 0 falhas (parsers sed e jq, 2026-12-10) |

### Pendências
- Nenhuma. PR #1 mergeado em `main` (`e739cac`).

## F1 · Cluster e base

Branch: `fase/F1-cluster-base`, PR #2. Decisões em [ADR 0002](adr/0002-base-cluster-gitops.md).

No caminho até o verde, o `gate-min` pegou três problemas que os testes estáticos não pegavam, todos corrigidos e registrados: `externalTrafficPolicy: Local` do Envoy descartando o NodePort no Kind; o plano do `tofu destroy` imprimindo o kubeconfig no log do CI; e o webhook do cert-manager inacessível com `ipBlock` restrito ao CIDR dos nós.

### Entregas
- [x] Módulo `kind-cluster`: Kind v1.35.8 sem CNI padrão e sem kube-proxy, registro local em 127.0.0.1:5001, workers por perfil (`min` 2, `full` 3), portas 80/443 só em 127.0.0.1
- [x] Módulos `k8s-base` (namespaces com PSA `restricted`, default-deny, DNS e same-namespace), `cilium` (1.20.5, kube-proxy replacement), `cert-manager` (v1.21.3) e `argocd` (chart 10.20.9, app v3.6.6, cache Valkey, AppProject `lakehouse`)
- [x] Stacks `infra/envs/dev/cluster` e `bootstrap` com state local criptografado (pbkdf2 + AES-GCM, passphrase gerada em `.state/`)
- [x] App-of-apps em `gitops/apps` (chart Helm): perfis (`enabled`) e `versions.lock.yaml` como única fonte de versões
- [x] Envoy Gateway v1.10.1 e `gitops/charts/platform-ingress` (CA de Dev, Gateway HTTPS, rota do Argo CD, NetworkPolicies) sincronizados pelo Argo CD
- [x] `make up`, `make down` e `make smoke`; smoke em `tests/smoke/f1/` (nós, HTTPS, apps, PSA, NetworkPolicy)
- [x] `gate-min.yml` sobe o perfil `min` no runner padrão e publica tempo e memória no resumo do job

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| `tofu test` dos módulos passa | verde | 32 testes em 5 módulos (`kind-cluster` 8, `k8s-base` 8, `cilium` 4, `cert-manager` 4, `argocd` 8), OpenTofu 1.13.11, 2026-12-10 |
| Charts próprios testados | verde | `helm unittest`: 19 testes (`apps` e `platform-ingress`); `kubeconform` dev/prod e perfis min/full, 2026-12-10 |
| `make up PROFILE=min` cria o cluster | verde | `gate-min` do PR #2, commit `ec700eb` ([run 48620961474](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/48620961474)): cluster pronto em 3m51s no runner padrão, 2026-12-10 |
| Argo CD em HTTPS e apps `Synced/Healthy` | verde | Mesmo run: `lakehouse-root`, `envoy-gateway` e `platform-ingress` Synced/Healthy; `02-argocd-https.sh` (200 com a CA de Dev, recusa sem a CA, 301 de HTTP) e `03-argocd-apps.sh` ok |
| PSS e default-deny (SEG-13, SEG-14) | verde | Mesmo run: `04-pod-security.sh` e `05-network-policy.sh` ok (smoke: 5 ok, 0 falhas) |
| Hooks bloqueiam o proibido | verde (local) | `tests/hooks/run.sh`: todos ok (parser sed; jq roda no CI) |

### Orçamento de recursos (RNF-11, perfil `min`)
Requests somados ≈ 2 GB (revisão k8s); `make up` + smoke em ~4 min no runner padrão (meta ≤ 15 min, RNF-07). Memória dos nós e tamanho das imagens por nó ficam no resumo do job `gate-min` de cada PR.

### Pendências
- ServiceMonitors (F5), login admin do Argo CD desligado após OIDC (feito na F2), restrição de egress do repo-server por FQDN (F9) e chart OCI do Envoy Gateway por digest (reagendado da F2 para a F9, ADR 0003). Ver ADR 0002.
- F1 concluída: PR #2 mergeado em `main` (`3ea0c74`). O login admin do Argo CD foi desligado na F2.

## F2 · Identidade e dados base

Branch: `fase/F2-identidade-dados`. Decisões em [ADR 0003](adr/0003-identidade-segredos-dados-base.md).

### Entregas
- [x] OpenBao 2.7.3 (modo dev) e External Secrets 2.15.0 na stack `bootstrap`; namespaces novos com PSA `restricted` e default-deny
- [x] Stack `secrets`: KV v2 `lakehouse`, Kubernetes auth, uma policy e um role por namespace, credenciais geradas (`random_password`); nenhum segredo em values
- [x] Chart `platform-secrets`: um `SecretStore` por namespace (sem `ClusterSecretStore`) e os `ExternalSecret`s
- [x] Operador CNPG 1.30.2 e chart `postgres`: Cluster `lakehouse-pg` (PostgreSQL 17.12), bancos e roles de Polaris, Keycloak e Superset, sem superusuário
- [x] SeaweedFS 4.57 (`allInOne`): bucket `lakehouse-dev` versionado, S3 autenticado, só o Polaris com chave; módulo `seaweedfs-storage` com `endpoint`, `region` e `bucket` (interface do S3 de Prod)
- [x] Keycloak 26.8.2 (chart próprio, imagem oficial) publicado em `https://keycloak.lakehouse.localtest.me`
- [x] Stack `config`: realm `lakehouse`, grupos `analyst-vendas`, `steward`, `data-eng` e `platform-admin`, claim `groups`, client `argocd`, 4 usuários de demonstração, eventos de login e admin
- [x] SSO do Argo CD (RBAC por grupo, admin local desligado) e rewrite do CoreDNS para a URL pública do Gateway
- [x] `make credentials` (lê do OpenBao) e smoke em `tests/smoke/f2/`

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| Testes de unidade | verde (local) | `tofu test`: 61 testes em 10 módulos (novos: `openbao` 5, `external-secrets` 4, `openbao-config` 5, `seaweedfs-storage` 3, `keycloak-realm` 6); `helm unittest`: 48 testes em 5 charts; hooks: 85 ok, 2026-12-10 |
| Lint estático | verde (local) | `scripts/lint/static.sh`: `tofu validate` das 4 stacks e 10 módulos, `trivy config` sem achados, `helm lint` + `kubeconform` dev/prod e perfis min/full |
| Login OIDC no Argo CD | verde | `gate-min` do PR #3, commit `60a3777` ([run 48826118728](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/48826118728)), 2026-12-11: `05-argocd-oidc.sh` (fluxo authorization code; platform-admin sincroniza, data-eng só lê, analyst-vendas sem acesso; admin local desligado) |
| `make credentials` mostra as senhas geradas; `git grep` não encontra segredos | verde | Mesmo run: `02-credentials.sh` (4 usuários, senhas ≥ 20 caracteres, senhas e chaves S3 fora do Git); `gitleaks` verde no job `lint` |
| Upload/download no bucket a partir de um pod de teste | verde | Mesmo run: `04-bucket.sh` (PUT/GET assinados, 403 anônimo, versionamento `Enabled`, chave efêmera) |
| SecretStore por namespace e isolamento entre namespaces | verde | Mesmo run: `01-external-secrets.sh` e `03-postgres.sh`; smoke 10 ok, 0 falhas (F1 + F2) |

### Orçamento de recursos (RNF-11, perfil `min`)
Estimativa: requests ≈ 4 GB (+1,9 GB: Keycloak 768 Mi, Postgres 512 Mi, SeaweedFS 256 Mi, OpenBao, ESO e operador CNPG 128 Mi cada) e cerca de +1,1 GB de imagens. Medição: `make up` + smoke em 5m53s no runner padrão (meta ≤ 15 min, RNF-07), 8 Applications Synced/Healthy; memória dos nós e imagens no resumo do job `gate-min`.

### Pendências
- O `gate-min` pegou quatro problemas que os testes estáticos não pegavam, todos corrigidos no PR: `rollout status` no StatefulSet do OpenBao (`OnDelete`); HTTPRoute do Keycloak criado antes do Service, que deixava o `platform-ingress` Degraded e travava as waves (rotas de componentes de waves posteriores ficam no chart do componente, `ownRoute`); `credentials.sh` sem bit de execução; e a validação da sessão OIDC no Argo CD 3.6, que ignora o `rootCA` (CA de Dev no trust store do `argocd-server`, ADR 0003).
- Revisões `k8s-reviewer` e `security-reviewer`: sem bloqueantes. Corrigidos na fase: apps só de Dev filtradas por `envs`, referência de Prod do Keycloak (RDS, `jdbc-ping`), memória e `Recreate` do Keycloak, values de Dev fora do chart, audience no Kubernetes auth, `full_scope_allowed = false`, admin local desligado por padrão, chave S3 do Polaris só efêmera no smoke, senhas fora de argv e de log. Aceitos com fase de saída: ver ADR 0003, Consequências.
- F5: ServiceMonitors/PodMonitors de Keycloak, SeaweedFS, CNPG, OpenBao e ESO; audit device do OpenBao e eventos do Keycloak no Loki.
- F9: tokens de escopo mínimo no lugar do token raiz, admin do realm master fora do Gateway, TLS no OpenBao, imagem otimizada do Keycloak com `readOnlyRootFilesystem`.

## F3 · Catálogo Apache Polaris

Branch: `fase/F3-catalogo-polaris`. Decisões em [ADR 0004](adr/0004-catalogo-polaris-sts.md), que troca `stsUnavailable: true` por credential vending real com o STS do SeaweedFS.

### Entregas
- [x] Apache Polaris 1.9.1 (chart oficial, imagens por digest), metadados no Postgres (`polaris_schema`), autenticação `mixed`: tokens do Keycloak com audiência `polaris`, grupos → principal roles; root só para bootstrap e governança
- [x] Bootstrap do realm por init container (admin tool 1.9.1, credencial por arquivo); rota `https://polaris.lakehouse.localtest.me` sem o endpoint de tokens internos (404 no Gateway)
- [x] STS do SeaweedFS: role `polaris-catalog-lakehouse` com trust só na identidade do Polaris, policy restrita ao prefixo `lakehouse/`, `defaultEffect: Deny`, sessão ≤ 1 h
- [x] Chart `polaris-bootstrap`: Job (a cada mudança) e CronJob (15 min) que reconciliam `governance/polaris/*.yaml`, revogam drift e recusam privilégio humano além de leitura em `gold` e no catálogo; app `polaris-network` (wave 3) com NetworkPolicies e o bloqueio dos tokens internos
- [x] Governança: catálogo `lakehouse`, namespaces `raw`/`bronze`/`silver`/`gold`, 6 principal roles, 9 catalog roles; só `svc-pipeline` escreve em `gold`
- [x] Keycloak: service accounts `svc-pipeline` e `svc-smoke`, client `pyiceberg` (authorization code + PKCE), `username` imutável
- [x] Smoke em `tests/smoke/f3/` (Polaris, PyIceberg com credencial vendida e teste negativo de escopo, 403 por grant) e imagem de teste com Trivy

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| Testes de unidade | verde (local) | 2026-12-15: `tofu test` 67 testes em 10 módulos (`seaweedfs-storage` 5, `keycloak-realm` 9); `helm unittest` 79 testes em 7 charts (`polaris-bootstrap` 14, `smoke-tests` 2); `pytest` do reconciliador: 37 testes (SEG-05 por lista de permitidos, roles `svc-*`, revogação de grants de tabela, arquivos de governança); hooks: 284 ok |
| Lint estático | verde (local) | `scripts/lint/static.sh` (tofu validate, trivy config, helm lint + kubeconform dev/prod e perfis) e `pre-commit run --all-files` |
| Smoke PyIceberg: criar, gravar, ler, time travel | verde | `gate-min` do PR #5, commit `b64cb6c` ([run 49645670536](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/49645670536)), 2026-12-15: `f3/02-pyiceberg.sh` como `svc-smoke`, com credencial vendida pelo STS (dois snapshots, 3 → 5 linhas, time travel de volta a 3) |
| Usuário sem grant recebe 403 | verde | Mesmo run: `f3/03-grants.sh` (analista 403 em `raw` e 200 em `silver`; analista e `data-eng` 403 ao criar tabela em `gold`; `data-eng` cria em `bronze`) |
| Credencial vendida só no prefixo da tabela, TTL ≤ 1 h; chave S3 só no Polaris | verde | Mesmo run: `f3/02-pyiceberg.sh` (escrita e listagem fora do prefixo negadas) e `f3/01-polaris.sh` (401 sem token, 404 nos tokens internos, nenhum ExternalSecret fora da lista lê `seaweedfs/*`); smoke 13 ok, 0 falhas (F1 a F3) |

### Orçamento de recursos (RNF-11, perfil `min`)
Estimativa: requests +0,9 GB (Polaris 768 Mi; Job e CronJob de governança 64 Mi cada, de curta duração) e as imagens do Polaris, do admin tool e do Python slim. Medição: `make up` + smoke em 6m21s no runner padrão (meta ≤ 15 min, RNF-07); memória dos nós e imagens no resumo do job `gate-min`.

### Pendências
- O primeiro `gate-min` (run 49642979310) pegou o `DROP ... PURGE` recusado pelo Polaris (`DROP_WITH_PURGE_ENABLED` vem desligado): a limpeza do smoke PyIceberg falhava e o `03-grants` deixava tabelas no bucket. Corrigido com `polaris.config.drop-with-purge.enabled` no catálogo (`governance/polaris/catalog.yaml`). O STS do SeaweedFS 4.57 funcionou sem troca de versão.
- Revisões `k8s-reviewer` e `security-reviewer`: corrigidos na fase o bloqueante (`CATALOG_MANAGE_ACCESS` do `platform-admin`, sem reconciliação de drift) e os importantes: lista de permitidos no SEG-05, roles `svc-*` exclusivas, `gold` sempre protegido, governança antes dos values de ambiente e com chaves obrigatórias, revogação de grants de tabela/view, `svc-smoke` no lugar do `svc-pipeline` nos testes, tokens internos fora do Gateway, teste negativo de escopo da credencial, rede do Polaris em wave anterior, guarda de `path` no app-of-apps, egress e `polaris-db` de Prod. Menores corrigidos: PKCE, `purge_table`, imagem de teste por digest com Trivy, lista de permitidos de ExternalSecrets do storage, `username` imutável, `storage.secret` só em Dev. Aceitos com fase de saída: ADR 0004, Consequências.
- F5: reduzir a identidade estática do SeaweedFS a `sts:AssumeRole`; ServiceMonitor do Polaris; eventos do Polaris e do job de governança no Loki.
- F9: `sslmode=verify-full`, external ID no STS de Dev, avaliar autenticação `external` em Prod.

## F4 · Engines

Branch: `fase/F4-engines`. Decisões em [ADR 0005](adr/0005-engines-trino-spark.md).

### Entregas
- [x] Trino 484 (chart oficial 1.45.0, imagem por digest): catálogo Iceberg REST com OAuth2 e `vended-credentials-enabled`, login OIDC do usuário, rota `https://trino.lakehouse.localtest.me`
- [x] `svc-trino` no Keycloak e no Polaris: só leitura em `bronze`, `silver` e `gold`
- [x] Chart `trino-access`: regras e grupos gerados de `governance/polaris/*.yaml` (até o OPA, F5), receptor do event listener (auditoria em JSON), NetworkPolicy e ServiceAccount sem token
- [x] Apache Spark Kubernetes Operator 1.1.0 (chart 1.9.0), com Role só no namespace `spark`
- [x] Imagem própria em `pipelines/spark` (Spark 4.1.4 + Iceberg 1.12.0), com jars por checksum, e job de ingestão como `svc-pipeline`
- [x] Cenários 1 e 2 em `demo/`, `make demo` e `make reset-data`; smoke em `tests/smoke/f4/`
- [x] `make up` aplica a stack `config` antes de esperar todas as apps

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| Testes de unidade | verde (local) | 2026-12-16: `tofu test` 68 testes em 10 módulos; `helm unittest` 99 testes em 9 charts; `pytest` 57 testes (governança, auditoria do Trino, gerador, cliente da demo) |
| Lint estático | verde (local) | `pre-commit run --all-files` e `scripts/lint/static.sh`, que agora renderiza também os charts oficiais do Trino e do operador |
| Subida e smoke no Kind | verde (CI) | 2026-12-16, [gate-min 49871513578](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/49871513578), commit `c7db7c3`: 16 apps Synced/Healthy em 7m58s; smoke 15 ok, 0 falha |
| Cenário 1: Spark como `svc-pipeline` grava `bronze` e `silver` | verde (CI) | Mesma execução: 174 s, com montagem e varredura da imagem; driver e executors sem credencial de storage |
| Cenário 2: mesma tabela no Trino e no PyIceberg, com time travel | verde (CI) | Mesma execução: 12 s; conteúdo igual ao do gerador no estado atual e na tag `lote_1` |

### Orçamento de recursos (RNF-11, perfil `min`)
Medido no CI: pico de 7,1 GiB (7.280 MiB) nos nós durante o `make demo`; numa execução anterior, 7,4 GiB. O `gate-min` falha acima de 12 GiB. Imagens comprimidas (estimativa): Trino 1,1 GB, Spark 0,8 GB, operador 0,1 GB.

### Pendências
- Conferir o total de imagens contra o limite de 10 GB (RNF-11): o `gate-min` publica o número no resumo do job, mas ainda não falha por ele.
- Spark 4.1.4: `MERGE` copy-on-write com view temporária sobre tabela Iceberg falha no planejamento ("No plan for TableReference"). Use `DataFrame.mergeInto`, como em `pipelines/spark/jobs/ingestao.py`; vale para os jobs da F6.
- Revisões `k8s-reviewer` e `security-reviewer`: sem bloqueantes. Corrigidos: OAuth2 do Trino só no coordinator (em Prod os workers não subiriam), senha e token fora dos tracebacks do CI, logs de pod fora do papel de leitura do Argo CD, audiência obrigatória por client, RPC do Spark autenticado e cifrado, receptor de auditoria sem linhas intercaladas, pico de memória medido no CI, charts oficiais das engines no lint e testes de acesso mais estritos.
- Aceitos com fase de saída (ADR 0005): grupos do Trino vêm do Git, e não do Keycloak (F5); tráfego interno em HTTP (F9); SBOM e assinatura da imagem do Spark (F9); autoscaling e HA em Prod (F9).
- F5: OPA no lugar das regras do `trino-access`, com máscara e filtro de linha (até lá, quem lê `silver` vê a PII fictícia em claro); ServiceMonitor do Trino e do operador; auditoria do Trino no Loki.
