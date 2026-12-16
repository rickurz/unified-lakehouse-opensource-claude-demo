# Unified Lakehouse Open Source

Prova de conceito executável de um **lakehouse 100% open source com segurança e governança de ponta a ponta**: do login do usuário até o objeto no storage, toda leitura é autenticada, autorizada, mascarada quando preciso e auditada. Sobe em Kind e traz uma referência para produção na AWS.

> **Estado:** em construção. As fases F1 (cluster Kind, Cilium, cert-manager, Envoy Gateway e Argo CD), F2 (OpenBao + External Secrets, PostgreSQL com CloudNativePG, SeaweedFS e Keycloak com login OIDC no Argo CD) F3 (catálogo Apache Polaris com credential vending real pelo STS do SeaweedFS e grants declarados em `governance/polaris/`) e F4 (Trino com login OIDC e auditoria, Spark com o operador oficial, e os cenários 1 e 2) estão implementadas; OPA, Superset e o painel de auditoria chegam na F5. Acompanhe em [`docs/STATUS.md`](docs/STATUS.md).

## O que a demonstração prova

1. **Uma cópia dos dados, várias engines:** tabelas Apache Iceberg servidas a Spark, Trino, PyIceberg e Superset por um único catálogo, o Apache Polaris.
2. **Identidade de ponta a ponta:** o mesmo usuário do Keycloak passa por Superset/Trino e chega ao Polaris, que entrega credenciais temporárias com escopo da tabela.
3. **Autorização em camadas:** tabela (RBAC do Polaris), linha e coluna (OPA no Trino) e objeto (credential vending).
4. **Governança visível:** classificação PII, máscara aplicada, linhagem e trilha de auditoria consultável.
5. **Tudo como código:** OpenTofu + GitOps (Argo CD), testado de ponta a ponta em Kind.

## Arquitetura

```
 Usuário ──OIDC──▶ Keycloak
    │
    ▼
 Superset / Trino / Spark / PyIceberg ──Iceberg REST──▶ Apache Polaris ──▶ PostgreSQL (metadados)
    │        ▲                                            │  RBAC + credenciais temporárias
    │        └── OPA (linha/coluna, tags do OpenMetadata) │
    ▼                                                     ▼
 Object storage (SeaweedFS em Dev, S3 em Prod) ◀── arquivos Parquet/Iceberg
```

Fluxo de uma query: o usuário entra no Trino via Keycloak → o Trino pede a tabela ao Polaris → o Polaris checa o RBAC e devolve metadados e credenciais com escopo do prefixo da tabela → o OPA aplica filtros de linha e máscaras de coluna → os workers leem os Parquet direto do storage → a consulta vai para a auditoria.

Detalhes, requisitos e plano de implementação: [`docs/PRD.md`](docs/PRD.md). Decisões: [`docs/adr/`](docs/adr/).

## Perfis

| Perfil | Cenários | Host (estimado) |
| --- | --- | --- |
| `min` | 1 a 7: lakehouse com segurança e governança essenciais | 16 GB RAM, 6 vCPU, 40 GB de disco |
| `full` | 1 a 11: + pipelines, metadados, linhagem, operação e hardening | 32 GB RAM, 10 vCPU, 80 GB de disco |

## Pré-requisitos

- Docker
- [mise](https://mise.jdx.dev/getting-started.html): instala as versões fixadas de `tofu`, `kind`, `kubectl`, `helm` e o resto (`.mise.toml`)
- `git`, `make` e bash ≥ 4.4 (macOS: `brew install bash`; Windows: WSL2)

## Quickstart

```bash
make tools                 # instala as ferramentas fixadas e os hooks de pre-commit
make lint test             # lint estático e testes de unidade
make up PROFILE=min        # cria o Kind e sobe a plataforma (Argo CD em https://argocd.lakehouse.localtest.me)
make demo                  # roda os cenários já implementados do perfil (1 e 2 na F4)
make credentials           # mostra os usuários de demonstração e as senhas geradas (lidas do OpenBao)
make down                  # destrói tudo
```

`make help` lista todos os alvos. Os alvos de fases ainda não implementadas falham com uma mensagem dizendo em qual fase chegam.

## Roteiro de demonstração

Passo a passo para apresentar ao vivo em [`demo/`](demo/README.md).

**Gate mínimo (`min`)**
1. Ingestão governada: Spark como `svc-pipeline` grava em `bronze` e `silver` pelo Polaris.
2. Uma cópia, várias engines: a mesma tabela lida no Trino e no PyIceberg, com time travel.
3. Login único: analista entra no Superset pelo Keycloak; o query log do Trino mostra o usuário dele.
4. Máscara e filtro: analista vê CPF mascarado e só as linhas do seu domínio; steward vê em claro.
5. Negação no catálogo: analista recebe 403 ao ler `raw` e é negado ao escrever em `gold`.
6. Storage fechado: engines sem chave de storage; bucket rejeita acesso anônimo.
7. Auditoria: painel de governança no Grafana com logins, negações e acessos a PII.

**Gate completo (`full`)**

8. Pipeline orquestrado: Airflow + Debezium + dbt publicando em `gold` via WAP.
9. Linhagem coluna a coluna no OpenMetadata, da origem ao dashboard.
10. Governança dirigida por metadados: coluna marcada como PII é mascarada em até 5 minutos, sem deploy.
11. Operação: compaction, `expire_snapshots`, rollback de tabela e restore do Postgres do Polaris.

## Stack

Apache Iceberg · Apache Polaris · Trino · Apache Spark · Apache Superset · Keycloak · Open Policy Agent · OpenMetadata + OpenLineage · SeaweedFS (Dev) / Amazon S3 (Prod) · PostgreSQL (CloudNativePG / RDS) · OpenBao + External Secrets · Cilium + Envoy Gateway · cert-manager · Argo CD · OpenTofu · Prometheus, Grafana, Loki, Tempo · Apache Airflow + dbt · Strimzi + Debezium · Kyverno · Trivy, Syft, Cosign.

Todos com licença aprovada pela OSI e imagens upstream oficiais. Versões em [`versions.lock.yaml`](versions.lock.yaml).

## Contribuindo

Veja [`CONTRIBUTING.md`](CONTRIBUTING.md). Vulnerabilidades: [`SECURITY.md`](SECURITY.md).

## Licença

[Apache 2.0](LICENSE).
