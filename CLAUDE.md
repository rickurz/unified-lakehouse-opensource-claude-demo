# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Contexto

Prova de conceito pública (Apache 2.0) do **Unified Lakehouse 100% open source** com segurança e governança de ponta a ponta: toda leitura, do login ao objeto no storage, é autenticada, autorizada, mascarada quando preciso e auditada.

- Requisitos em `docs/PRD.md` com IDs estáveis (`RF-xx`, `SEG-xx`, `RNF-xx`) e cenários de demonstração 1 a 11. Cite os IDs em commits, testes e ADRs.
- Estado da implementação em `docs/STATUS.md`. Decisões fora do PRD vão para `docs/adr/NNNN-titulo.md`.
- Perfis: `min` (gate mínimo, F0–F5) e `full` (gate completo, F6–F9). Uma fase por sessão, numa branch `fase/<Fx>-<nome>`.
- A raiz do repositório corresponde ao `lakehouse/` da árvore do PRD.
- Regras detalhadas: @.claude/rules/opentofu.md @.claude/rules/kubernetes.md @.claude/rules/security.md

## Decisões fechadas (só mudam com ADR)

- Apache Iceberg (format-version 2 por padrão; v3 só por tabela, depois de validar Trino, Spark e PyIceberg) + **Apache Polaris** como catálogo Iceberg REST único.
- Dev = Kind + SeaweedFS (STS do SeaweedFS com credential vending real, ADR 0004; a chave estática que chama o STS fica só no Polaris) + CNPG. **Nunca MinIO, nunca imagens Bitnami**; use sempre imagens upstream oficiais.
- Só software com licença OSI. Versões fixadas em `versions.lock.yaml` (fixe a última patch estável, nunca abaixo do piso do PRD).
- Testes só no Kind. Os módulos `aws-*` e `infra/envs/prod` são referência: `tofu validate`, `tflint`, `trivy config` e `tofu test` com `mock_provider`. **Nunca `apply` fora de `infra/envs/dev`, nunca comandos `aws`.**

## Arquitetura (visão geral)

**Fluxo de uma query:** usuário → OIDC (Keycloak) → Trino/Superset → `loadTable` no Polaris (RBAC + `allowedLocations`) → Polaris devolve `metadata.json` + credenciais com escopo do prefixo da tabela (credential vending) → OPA aplica filtros de linha e máscaras de coluna → workers leem o Parquet direto do storage → query log para a auditoria (Loki).

**Autorização em camadas** (cada uma tem uma fonte da verdade própria):
| Camada | Mecanismo | Fonte |
| --- | --- | --- |
| Tabela | RBAC do Polaris (principal roles → catalog roles → privilégios) | `governance/polaris/*.yaml` |
| Linha/coluna | OPA no Trino (Rego), dirigido por tags PII do OpenMetadata | `governance/opa/*.rego` |
| Objeto | Credential vending, TTL ≤ 1 h | configuração do catálogo |
| Cluster | K8s RBAC + Argo CD Projects | Git |

Invariantes que atravessam vários componentes:
- Engines (Trino, Spark, Superset, Airflow) **nunca** têm credencial de storage; só o Polaris tem (cenário 6).
- Spark/Flink não aplicam filtros de linha/coluna: só service accounts de pipeline leem tabelas sensíveis por eles. Analistas leem dados sensíveis apenas via Trino (SEG-08).
- O Superset conecta ao Trino **com impersonação** do usuário OIDC; o RLS do próprio Superset não é usado, e o SA do Superset não tem grants de leitura (SEG-19).
- Nenhum grupo humano escreve em `gold`; só o SA do pipeline publica, via WAP (SEG-05).
- Medallion por namespace: `raw`, `bronze`, `silver`, `gold`, `sandbox_<time>`.

**Divisão IaC × GitOps:**
0. `infra/envs/<env>/cluster` (OpenTofu): Kind em Dev; VPC/EKS/S3/RDS/KMS/IAM em Prod.
1. `.../bootstrap` (OpenTofu): Cilium, cert-manager, OpenBao, External Secrets, Argo CD e o app-of-apps.
2. App-of-apps (`gitops/apps/`, chart Helm) gera uma Application por componente ligado em `gitops/profiles/{min,full}.yaml` (chave `enabled`), com chart e imagens de `versions.lock.yaml` (chave `components`): uma única fonte de versões para OpenTofu e Argo CD. Values em `gitops/values/{base,dev,prod}/<componente>.yaml`. O Argo CD sincroniza o **commit publicado** no GitHub (ADR 0002): mudanças em `gitops/` exigem push antes do `make up`.
3. `.../secrets` e `.../config` (OpenTofu, ADR 0003): `secrets` configura o OpenBao (KV, Kubernetes auth, uma policy por namespace) e gera as credenciais; `config` cria realm, clients, grupos e usuários de demonstração no Keycloak e o SSO do Argo CD.
4. Catálogo Polaris: jobs idempotentes (chart `polaris-bootstrap`) aplicam `governance/polaris/*.yaml` via API de management.

Uma stack por camada, cada uma com state próprio (Dev: `infra/envs/dev/.state/`, fora do Git; state criptografado com `encryption {}`).

**Perfis:** `min` (F0–F5, cenários 1–7, precisa caber no runner padrão do GitHub: ≤ 12 GB de RAM, ≤ 10 GB de imagens, RNF-11) e `full` (F6–F9, cenários 1–11, máquina de 32 GB). O perfil `min` só cresce com ADR.

**polaris-console** (`apps/polaris-console/`, Python 3.12 + Streamlit): sem privilégio próprio (repassa o token do usuário ao Polaris), nunca lê dados nem pede vended credentials, stateless, ≤ 256 MB e meta de ≤ 2.000 linhas. O modo de escrita é `direct` (Dev) ou `gitops` (gera patch em `governance/polaris/`). Toda escrita gera log JSON de auditoria; segredos de principal nunca são logados.

## Regras

- Nenhum segredo no Git: OpenBao + ExternalSecret. As credenciais de demo são geradas no bootstrap e exibidas por `make credentials`.
- `kubectl`, `helm` e `argocd` só com `--context kind-lakehouse`.
- Todo Pod: PSS `restricted`, requests/limits e probes. Todo namespace: NetworkPolicy default-deny com liberações explícitas.
- Componente novo segue o checklist do `/add-component`: versão no lock, chart, values base/dev/prod, NetworkPolicy, ServiceMonitor, perfis, teste de integração e linha no README.
- Antes de configurar um componente, leia a doc oficial da versão fixada.
- Módulos OpenTofu: `required_version = "~> 1.12"`, `.terraform.lock.hcl` versionado, `variables.tf` tipadas com `validation` e `tofu test` por módulo.
- Dados de demo são sintéticos com seed fixa (PII fictícia: CPF, e-mail, telefone).

## Fluxo de trabalho

`/implement-phase <fase>` → aprovação do plano → implementação → `/verify-phase <fase>` (o subagent `test-runner` roda lint, testes, Kind e cenários) → `k8s-reviewer` e `security-reviewer` em paralelo → atualizar `docs/STATUS.md` e `CHANGELOG.md` → PR com o checklist de aceite. Uma fase só começa com o aceite da anterior verde. Componente novo: `/add-component <nome>`. Cenário de demo: `/demo-scenario <n>`.

Commits seguem Conventional Commits citando IDs, ex.: `feat(polaris): grants por domínio [SEG-04]`.

## Comandos

O `Makefile` é a interface única; o CI usa os mesmos alvos. Alvos de fases futuras saem com código 2 e dizem em qual fase chegam (macro `not_implemented`); `ENV=prod` é recusado em `up`/`down`.

```
make tools                   # mise install + pre-commit install
make up PROFILE=min|full     # (F1) cria Kind, aplica stacks OpenTofu, espera Argo CD Healthy, roda smoke
make demo                    # (F4) cenários já implementados do perfil ativo
make down                    # (F1) destrói tudo, sem volumes órfãos
make gate-full               # (F9) perfil full + cenários 1–11
make lint                    # pre-commit --all-files + scripts/lint/static.sh (tofu validate, trivy, opa check, helm|kubeconform)
make lint-fast               # pre-commit só nos arquivos alterados; roda no hook Stop
make test                    # scripts/test/unit.sh: hooks, tofu test, opa test, kyverno test, helm unittest, pytest
make credentials | reset-data
```

- Os scripts de lint e teste descobrem o que validar pelo `git ls-files`: um módulo, chart ou política nova entra no lint e nos testes sem precisar editar o Makefile, mas só depois de rastreada pelo Git (`git add`).
- Um teste Python: `cd <projeto> && uv run pytest caminho/test_x.py::test_y`. Testes dos hooks: `bash tests/hooks/run.sh`.
- Ferramentas em versões exatas no `.mise.toml`; hooks do pre-commit são `language: system` e usam esses binários.

## Hooks do Claude Code (`.claude/hooks/`)

`guard-commands.sh` bloqueia `kubectl`/`helm`/`argocd` fora de `kind-lakehouse`, `tofu apply/destroy/state` fora de `infra/envs/dev`, qualquer `aws`, `git push` forçado e `rm -rf` fora do repositório. `guard-files.sh` bloqueia escrita em `*.tfstate`, `.env*` e kubeconfig, e conteúdo que o gitleaks marque como segredo. `format-changed.sh` formata (tofu fmt, ruff, prettier, opa fmt), `stop-lint.sh` roda `make lint-fast` ao fim do turno, e `reinject-status.sh` devolve o `docs/STATUS.md` após compactação. Se um hook bloquear, mude a abordagem; não contorne. Ao mudar um hook, acrescente casos em `tests/hooks/run.sh`. Sem `jq`, os hooks usam um parser sed de fallback, e os testes rodam com os dois.
