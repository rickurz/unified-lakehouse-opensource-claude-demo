# PRD — Unified Lakehouse Open Source

Dec 9, 2026 · @Ricardo Kurz dos Santos

## Visão geral

Este PRD define uma **demonstração executável da arquitetura Unified Lakehouse 100% open source**, com segurança e governança de ponta a ponta: do login do usuário até o objeto no storage, toda leitura é autenticada, autorizada, mascarada quando preciso e auditada. A mesma base sobe em Kind para demonstração e traz um guia de referência para produção na AWS, a cargo de quem fizer fork. O projeto é publicado no GitHub como prova de conceito aberta, sob licença Apache 2.0.

### O que a demonstração prova

1. **Uma cópia dos dados, várias engines**: tabelas Apache Iceberg servidas a Spark, Trino, PyIceberg e Superset por um único catálogo, o Apache Polaris.
2. **Identidade de ponta a ponta**: o mesmo usuário do Keycloak passa por Superset/Trino e chega ao Polaris, que entrega credenciais temporárias com escopo da tabela.
3. **Autorização em camadas**: tabela (RBAC do Polaris), linha e coluna (OPA no Trino) e objeto (credential vending).
4. **Governança visível**: classificação PII, máscara aplicada, linhagem e trilha de auditoria consultável.
5. **Tudo como código**: OpenTofu + GitOps, testado de ponta a ponta em Kind, com módulos de referência para a AWS.

### Dois gates de subida

| Gate | Perfil | O que prova | Onde roda | Host Dev (estimado) |
| --- | --- | --- | --- | --- |
| Mínimo | `min` | Lakehouse com segurança e governança essenciais: cenários 1 a 7 do roteiro de demonstração | Kind, em laptop ou no runner padrão do GitHub | 16 GB RAM, 6 vCPU |
| Completo | `full` | Plataforma inteira: pipelines, catálogo de metadados, linhagem, operação e hardening: cenários 1 a 11 | Kind, em máquina com 32 GB | 32 GB RAM, 10 vCPU |

### Não-objetivos

- Multi-região ativo-ativo.
- Delta Lake e Hudi (somente Iceberg).
- Camada semântica e feature store completas.
- Software sem licença OSI na stack. Em Prod, serviços gerenciados da AWS (EKS, S3, RDS, KMS) são usados só como infraestrutura, e cada um tem um equivalente open source em Dev.

### Métricas de sucesso

| Métrica | Meta |
| --- | --- |
| Gate mínimo do zero (`make up PROFILE=min`) | ≤ 15 min |
| Gate completo do zero (`make up PROFILE=full`) | ≤ 30 min |
| Roteiro de demonstração automatizado (`make demo`) | 100% dos cenários do perfil passam em Kind |
| Pods de engines sem credencial de storage (cenário 6) | 100% |
| Mudanças de infra fora do Git | 0 (drift detectado em ≤ 24 h) |

## Arquitetura de referência

Todas as engines leem e escrevem as mesmas tabelas Iceberg por meio de um único catálogo REST; o catálogo devolve metadados e credenciais temporárias, e a engine acessa os arquivos direto no object storage.

&#91;embedded content: arquitetura de referência · 4 camadas + governança + plataforma\]

Governança e segurança atravessam todas as camadas: identidade no Keycloak, permissões de tabela no Polaris, de linha e coluna no OPA, e contexto de negócio e linhagem no OpenMetadata.

### Fluxo de uma query

1. O usuário entra no Trino via OIDC (Keycloak) e executa `SELECT` em `gold.vendas`.
2. O Trino chama `loadTable` no Polaris com o token do serviço e pede vended credentials.
3. O Polaris verifica o RBAC, valida o caminho contra `allowedLocations` e devolve o `metadata.json` e credenciais STS com escopo no prefixo da tabela.
4. O OPA aplica filtros de linha e máscaras de coluna conforme o papel do usuário e as tags do OpenMetadata.
5. Os workers do Trino leem os Parquet direto do S3; o query log vai para a auditoria.

## Stack tecnológica

Todos os componentes têm licença aprovada pela OSI e são instalados a partir de imagens oficiais do projeto (nunca Bitnami). As versões abaixo são o piso; o Claude Code deve fixar a última patch estável disponível no momento da implementação e registrar em `versions.lock.yaml`.

| Camada | Componente | Versão alvo | Licença | Por que este |
| --- | --- | --- | --- | --- |
| Formato de tabela | [Apache Iceberg](https://iceberg.apache.org/releases/) | 1.11.x+ (1.12 disponível) | Apache 2.0 | Padrão de fato; spec v2 estável, v3 (variant, geo, row lineage) opt-in |
| Catálogo técnico | [Apache Polaris](https://dlthub.com/discover/apache-polaris) | 1.9.x | Apache 2.0 | Decisão fechada. Top-level project ASF desde fev/2026; Iceberg REST, RBAC e credential vending |
| Metastore do catálogo | PostgreSQL: CloudNativePG (Dev) / Amazon RDS Multi-AZ (Prod) | PG 17 / CNPG 1.2x | Apache 2.0 / PostgreSQL | Mesmo motor nos dois ambientes; em Prod o RDS assume backup, failover e patching |
| Object storage (Prod) | Amazon S3 (SSE-KMS, versionamento) | gerenciado | Serviço AWS (infra) | STS nativo: o Polaris assume uma role IAM e entrega credenciais com escopo da tabela |
| Object storage (Dev) | SeaweedFS | 3.x | Apache 2.0 | Leve para Kind; chaves estáticas com `stsUnavailable: true` (só Dev) |
| SQL interativo | [Trino](https://trino.io/docs/current/release/release-482.html) | 482+ | Apache 2.0 | Iceberg REST com OAuth2 e vended credentials renováveis |
| Batch / ELT | Apache Spark + [Spark Kubernetes Operator](https://release-test.apache.org/catalog/spark-kubernetes-operator) | Spark 4.1 / operator 0.9+ | Apache 2.0 | Operador oficial ASF; Iceberg 1.11+ suporta Spark 4.1 |
| Streaming | Apache Flink + Flink Kubernetes Operator | Flink 2.1 | Apache 2.0 | Escrita contínua em Iceberg (fase opcional) |
| Ingestão | Strimzi (Kafka) + Debezium + Iceberg Kafka Connect sink | Kafka 4.x | Apache 2.0 | CDC e eventos direto para Iceberg |
| Orquestração | Apache Airflow (chart oficial) | 3.x | Apache 2.0 | DAGs de ingestão, dbt e manutenção de tabelas |
| Transformação | dbt-core + dbt-trino / dbt-spark | 1.10+ | Apache 2.0 | SQL versionado com testes |
| Python leve | PyIceberg / DuckDB | PyIceberg 0.12+ | Apache 2.0 / MIT | Smoke tests e notebooks |
| BI e visualização | Apache Superset | 6.1.x | Apache 2.0 | Dashboards e SQL Lab sobre o Trino; login OIDC via Keycloak; cache e workers Celery em Valkey (BSD) |
| Console do catálogo | polaris-console (Streamlit, desenvolvido no projeto) | — | Apache 2.0 | Árvore do catálogo e gestão de permissões do Polaris com o token do próprio usuário |
| Identidade (AuthN) | Keycloak | 26.x | Apache 2.0 | OIDC central para usuários, serviços e engines |
| Autorização em engine | Open Policy Agent (plugin Trino) | 1.x | Apache 2.0 | Políticas de linha/coluna como código (Rego) |
| Metadados, linhagem | OpenMetadata + OpenLineage | OM 1.12+ | Apache 2.0 | Catálogo de negócio, glossário, PII tags, linhagem |
| Segredos | OpenBao + External Secrets Operator | OpenBao 2.x | MPL 2.0 / Apache 2.0 | Fork aberto do Vault; nada sensível no Git |
| Certificados | cert-manager | 1.1x | Apache 2.0 | TLS automático; CA própria em Dev |
| Rede | Cilium + Gateway API (Envoy Gateway) | Cilium 1.1x | Apache 2.0 | NetworkPolicy L3–L7, Hubble; ingress-nginx foi descontinuado |
| Políticas no cluster | Kyverno | 1.1x | Apache 2.0 | Pod Security, verificação de assinatura de imagem |
| GitOps | Argo CD | 3.x | Apache 2.0 | Reconciliação contínua e detecção de drift |
| IaC | [OpenTofu](https://opentofu.org/blog/opentofu-1-12-0/) | 1.12.x | MPL 2.0 | Criptografia de state, locking nativo no backend S3 |
| Observabilidade | Prometheus, Grafana, Loki, Tempo, OpenTelemetry Collector | atuais | Apache 2.0 / AGPL | Métricas, logs, traces |
| Backup | CNPG Barman + Velero | atuais | Apache 2.0 | Postgres PITR + recursos do cluster |
| Supply chain | Trivy, Syft, Cosign | atuais | Apache 2.0 | Scan, SBOM, assinatura |

### Decisões e alternativas

- **Catálogo: Apache Polaris (decidido).** É projeto top-level da ASF, tem [chart Helm oficial](https://polaris.apache.org/releases/1.7.0/helm-chart/) e na AWS faz credential vending nativo com STS. Todas as engines falam Iceberg REST, então o catálogo não fica acoplado a nenhuma delas.
- **Object storage**: Amazon S3 em Prod e SeaweedFS em Dev. O MinIO Community Edition [entrou em modo manutenção em dez/2025 e foi arquivado em fev/2026](https://www.linux.org/threads/lwn-net-a-look-at-minio-alternatives-ceph-and-garage.68189/). Sem STS, o Polaris exige [`stsUnavailable: true` e chaves estáticas](https://polaris.apache.org/releases/1.7.0/configuration/configuring-polaris-for-production/configuring-aws-s3-cloud-storage-specific/), aceitável só em Dev; o credential vending real com STS fica para quem implantar na AWS.
- **Serviços AWS como infraestrutura**: EKS, S3, RDS e KMS reduzem operação em Prod sem trocar a stack de software. Toda aplicação continua open source e portável para outro Kubernetes com S3-compatível.
- **Imagens**: a [Broadcom encerrou o catálogo gratuito da Bitnami](https://thenewstack.io/broadcom-ends-free-bitnami-images-forcing-users-to-find-alternatives/); todos os charts usam imagens upstream.
- **Metadados**: OpenMetadata é o padrão; DataHub é alternativa equivalente (também consome OpenLineage).

## Ambientes e perfis de subida

Dois perfis (`min` e `full`) rodam em Kind; a coluna Prod (AWS) abaixo é referência para forks, sem testes no projeto. Os módulos e charts são os mesmos; perfil e ambiente mudam só quais apps o Argo CD liga e quais valores usam.

### Componentes por perfil

| Componente | `min` | `full` |
| --- | --- | --- |
| Cilium, cert-manager, Envoy Gateway, Argo CD | ✓ | ✓ |
| Object storage (SeaweedFS em Dev, S3 em Prod) | ✓ | ✓ |
| PostgreSQL (CNPG em Dev, RDS em Prod) | ✓ | ✓ |
| Keycloak | ✓ | ✓ |
| OpenBao + External Secrets | ✓ | ✓ |
| Apache Polaris | ✓ | ✓ |
| Trino + OPA | ✓ | ✓ |
| Spark Kubernetes Operator | ✓ | ✓ |
| Apache Superset + Valkey | ✓ | ✓ |
| polaris-console (Streamlit) | ✓ | ✓ |
| Prometheus, Grafana, Loki (inclui auditoria) | ✓ | ✓ |
| Apache Airflow + dbt | — | ✓ |
| Strimzi (Kafka) + Debezium | — | ✓ |
| OpenMetadata + OpenLineage | — | ✓ |
| Tempo, OpenTelemetry Collector, Velero | — | ✓ |
| Apache Flink | — | opcional |
| Kyverno | `Audit` | `Enforce` |

### Dev (Kind) e referência Prod (AWS)

| Aspecto | Dev (Kind) | Prod (AWS) |
| --- | --- | --- |
| Cluster | Kind: 1 control-plane + 2 workers (`min`) ou 3 workers (`full`) | Amazon EKS 1.35+ em 3 AZs; node groups gerenciados + Karpenter |
| Rede | Cilium | Amazon VPC CNI + Cilium em modo chaining (NetworkPolicy, Hubble) |
| Entrada | Envoy Gateway + `*.lakehouse.localtest.me` | Envoy Gateway atrás de NLB (AWS Load Balancer Controller) + Route 53 |
| TLS | cert-manager com CA self-signed | cert-manager com Let's Encrypt (DNS-01 no Route 53) ou CA corporativa |
| Object storage | SeaweedFS, chaves estáticas | Amazon S3 com credential vending via STS |
| PostgreSQL | CNPG, 1 instância | Amazon RDS for PostgreSQL Multi-AZ |
| Acesso dos pods à AWS | não se aplica | EKS Pod Identity (sem chaves de acesso) |
| Segredos | OpenBao em modo dev | OpenBao HA (Raft, 3 nós) com auto-unseal no AWS KMS |
| Imagens | Registro local do Kind | Amazon ECR, imagens assinadas com Cosign |
| Observabilidade | Armazenamento local, retenção 24 h | Loki e Tempo em S3; retenção 15 d (métricas), 30 d (logs), 1 ano (auditoria) |
| Réplicas | 1 por serviço | HA: Polaris ≥ 2, Keycloak ≥ 2, Trino com autoscaling de workers |

### Experiência do desenvolvedor

- `make up PROFILE=min` ou `make up PROFILE=full`: cria o cluster Kind, aplica as stacks OpenTofu, espera o Argo CD ficar `Healthy` e roda o smoke test.
- `make demo`: executa o roteiro de demonstração do perfil ativo e imprime o resultado de cada cenário.
- `make down`: destrói tudo, sem volumes órfãos.
- Ferramentas fixadas com `mise`: `tofu`, `kind`, `kubectl`, `helm`, `argocd`, `aws`, `kyverno`, `opa`, `trivy`, `pre-commit`.
- CI no GitHub Actions: lint e gate mínimo em todo PR, no runner padrão; gate completo com `make gate-full` em máquina de 32 GB ou runner self-hosted. Nada roda na AWS.

## Referência para produção na AWS

A recomendação para Prod é Amazon EKS com S3, RDS for PostgreSQL e KMS como infraestrutura gerenciada, mantendo toda a stack de software open source. O ganho principal é credential vending real via STS e nenhum componente com estado crítico operado pelo time (sem Ceph, sem Postgres próprio). Esta seção é um guia para quem fizer fork e quiser levar a PoC à AWS. O projeto entrega os módulos OpenTofu de referência validados só estaticamente; não faz deploy nem roda testes na AWS.

### Topologia recomendada

| Camada | Configuração recomendada |
| --- | --- |
| Contas | Na PoC, uma única conta. Para produção real: AWS Organizations com contas separadas: `lakehouse-prod`, `lakehouse-staging` (efêmera, para testes), `log-archive` e `security`. SCPs impedem desligar o CloudTrail e criar usuários IAM com chave de acesso |
| Região | Variável `aws_region` (padrão `us-east-1`); em produção real, escolher por residência de dados (LGPD) e latência |
| Rede | VPC em 3 AZs; nós e RDS em subnets privadas; subnets públicas só para NLB e NAT. VPC endpoints para S3 (gateway), STS, KMS, ECR e CloudWatch Logs, com endpoint policy limitada aos buckets do lakehouse |
| Kubernetes | [Amazon EKS](https://aws.amazon.com/about-aws/whats-new/2026/06/amazon-eks-distro-kubernetes-version-1-36) 1.35+ com endpoint privado, add-ons gerenciados (VPC CNI, CoreDNS, kube-proxy, EBS CSI, Pod Identity Agent), nós Bottlerocket e audit log do control plane ligado |
| Computação | Node group on-demand para serviços de plataforma (Polaris, Keycloak, OpenBao, Trino coordinator). Karpenter para Trino workers e executores Spark, com spot onde a carga tolera interrupção |
| Dados | Buckets por domínio ou camada medallion; SSE-KMS com chave própria e S3 Bucket Key; versionamento; Block Public Access; Object Ownership `BucketOwnerEnforced`; bucket policy negando tráfego sem TLS e acesso fora do VPC endpoint |
| Metastore | RDS for PostgreSQL Multi-AZ, criptografado com KMS, PITR ligado. Instância dedicada ao Polaris; outra compartilhada por Keycloak, Superset, Airflow e OpenMetadata |
| Chaves | KMS com chaves separadas para S3, RDS, EBS, auto-unseal do OpenBao e state do OpenTofu; rotação automática |
| Entrada | NLB com TLS passthrough até o Envoy Gateway; Route 53; AWS WAF opcional na frente de Superset e Keycloak |
| Imagens | Amazon ECR com scan on push e tags imutáveis |
| Auditoria AWS | CloudTrail da organização, incluindo data events dos buckets do lakehouse, entregue na conta `log-archive` |
| Detecção | GuardDuty (proteção de EKS e S3), Security Hub e AWS Config |

### Identidade AWS dos componentes

Nenhum pod usa chave de acesso estática. Cada ServiceAccount recebe uma role IAM via [EKS Pod Identity](https://docs.aws.amazon.com/en_us/eks/latest/userguide/pod-identities.html); o Polaris usa a cadeia padrão de credenciais do SDK da AWS, então funciona com Pod Identity ou IRSA ([guia de S3 do Polaris](https://polaris.apache.org/releases/1.7.0/configuration/configuring-polaris-for-production/configuring-aws-s3-cloud-storage-specific/)).

| ServiceAccount | Role IAM | Permissões |
| --- | --- | --- |
| `polaris/polaris` | `polaris-server` | Somente `sts:AssumeRole` nas roles `polaris-catalog-*`, com external ID |
| (assumida pelo Polaris) | `polaris-catalog-<catalogo>` | S3 nos prefixos do catálogo + KMS `Decrypt`/`GenerateDataKey`; trust apenas em `polaris-server` com external ID |
| Trino, Spark, Superset, Airflow | nenhuma | Acessam S3 só por vended credentials devolvidas pelo Polaris |
| `openbao/openbao` | `openbao-unseal` | KMS `Encrypt`/`Decrypt` na chave de unseal; escrita no bucket de snapshots do Raft |
| Loki, Tempo, Velero | uma role cada | Leitura e escrita só no próprio bucket |
| cert-manager, AWS Load Balancer Controller, Karpenter | uma role cada | Políticas mínimas publicadas por cada projeto |

### Sizing inicial

Ponto de partida estimado, a validar no teste de carga da fase F9.

| Workload | Configuração inicial |
| --- | --- |
| Plataforma (node group on-demand) | 3× m7i.2xlarge, um por AZ |
| Trino coordinator | 1× r7i.2xlarge dedicado |
| Trino workers (Karpenter) | r7i.4xlarge, 2 a 10 nós |
| Executores Spark (Karpenter, spot) | m7i/r7i, sob demanda dos jobs |
| RDS Polaris | db.r7g.large Multi-AZ |
| RDS compartilhado | db.r7g.large Multi-AZ |

### Custos

- Tags obrigatórias (`project`, `env`, `owner`, `data-domain`) via `default_tags` do provider AWS.
- Karpenter com consolidação; Spark em spot; mínimo de workers Trino reduzido fora do horário comercial.
- Lifecycle do S3 expira versões não correntes após o prazo de retenção de snapshots Iceberg; Intelligent-Tiering em `raw` e `bronze`.
- AWS Budgets com alerta por conta.

### Checklist para quem implantar

- [ ] Nenhuma chave de acesso IAM em uso; todos os pods com Pod Identity
- [ ] Credential vending validado: Trino e Spark sem nenhuma credencial S3 configurada
- [ ] Buckets com Block Public Access, SSE-KMS e política TLS-only verificados pelo AWS Config
- [ ] RDS Multi-AZ com restore PITR testado
- [ ] OpenBao com auto-unseal no KMS e snapshot do Raft em S3
- [ ] CloudTrail com data events de S3 e audit log do EKS chegando à conta `log-archive`
- [ ] Teste de carga do Trino e exercício de restore concluídos
- [ ] `make demo` com o perfil `full` verde no EKS de Prod

## IaC com OpenTofu e GitOps

O OpenTofu cria o cluster e a base da plataforma; o Argo CD instala e reconcilia as aplicações. Essa divisão evita que o `tofu apply` gerencie dezenas de releases Helm e dá detecção de drift contínua.

### Divisão de responsabilidades

| Camada | Ferramenta | Exemplos |
| --- | --- | --- |
| 0. Cluster | OpenTofu (stack `cluster`) | Kind em Dev; VPC, EKS, buckets S3, RDS, chaves KMS e roles IAM (Pod Identity) em Prod; namespaces base |
| 1. Bootstrap | OpenTofu (stack `bootstrap`) | Cilium, cert-manager, OpenBao, External Secrets, Argo CD e o app-of-apps |
| 2. Plataforma | Argo CD (ApplicationSets) | SeaweedFS e CNPG (só Dev), Superset, Keycloak, Polaris, Trino, Spark operator, Airflow, OpenMetadata, observabilidade |
| 3. Configuração lógica | OpenTofu (stack `config`) | Realms, clients e grupos no Keycloak (provider `keycloak/keycloak`); políticas e roles no OpenBao (provider `vault`) |
| 4. Catálogo | Jobs idempotentes geridos pelo Argo CD | Catálogos, principals, catalog roles e grants no Polaris via API de management, a partir de YAML declarativo |

### Estrutura do repositório

```
lakehouse/
├── CLAUDE.md                     # regras para o Claude Code
├── Makefile                      # up, down, demo, smoke, lint, test (PROFILE=min|full, ENV=dev|prod)
├── .mise.toml                    # versões de ferramentas
├── versions.lock.yaml            # versões fixadas de charts e imagens
├── infra/
│   ├── modules/
│   │   ├── kind-cluster/
│   │   ├── aws-network/          # VPC, subnets, VPC endpoints
│   │   ├── aws-eks/              # EKS, add-ons, Karpenter, Pod Identity
│   │   ├── aws-lakehouse-storage/ # buckets, KMS, bucket policies, lifecycle
│   │   ├── aws-polaris-iam/      # polaris-server + polaris-catalog-*
│   │   ├── aws-rds/
│   │   ├── k8s-base/             # namespaces, PSA labels, quotas
│   │   ├── cilium/
│   │   ├── cert-manager/
│   │   ├── openbao/
│   │   ├── argocd/
│   │   └── keycloak-config/
│   └── envs/
│       ├── dev/{cluster,bootstrap,config}/
│       └── prod/{aws,bootstrap,config}/
├── gitops/
│   ├── apps/                     # ApplicationSets filtrados por perfil
│   ├── profiles/{min,full}.yaml  # quais apps cada perfil liga
│   ├── charts/                   # polaris-bootstrap, demo, smoke-tests
│   └── values/{base,dev,prod}/<componente>.yaml
├── governance/
│   ├── polaris/                  # catálogos, roles, grants (YAML)
│   ├── opa/                      # políticas Rego + testes
│   └── kyverno/
├── apps/polaris-console/         # console Streamlit do Polaris
├── bi/superset/                  # dashboards e datasets exportados (YAML)
├── pipelines/{airflow,dbt,spark}/
├── demo/                         # roteiro de demonstração e dados sintéticos com PII fictícia
├── tests/{smoke,integration,policy}/
└── docs/adr/                     # decisões de arquitetura
```

### Regras de OpenTofu

- Versão fixada (`required_version = "~> 1.12"`) e providers com `.terraform.lock.hcl` versionado.
- State remoto no S3 da conta de Prod, com locking nativo do backend S3; em Dev, state local em `infra/envs/dev/.state/` (ignorado pelo Git).
- Criptografia de state e plan habilitada (`encryption {}` com `pbkdf2` em Dev e chave do AWS KMS em Prod).
- Uma stack por camada, cada uma com state próprio; dependências via `terraform_remote_state` ou outputs passados pelo Makefile.
- Módulos com `variables.tf` tipadas e `validation`, `outputs.tf` documentados, e `tofu test` para cada módulo.
- CI: `tofu fmt -check`, `tofu validate`, `tflint`, `trivy config`, `tofu plan` com o plan publicado no PR. `apply` restrito a infra/envs/dev neste projeto; Prod é responsabilidade de quem fizer fork.
- Detecção de drift: job diário com `tofu plan -detailed-exitcode`; Argo CD em `selfHeal: true` para a camada 2.

## Requisitos funcionais

Cada requisito tem um ID estável para ser referenciado em commits, testes e ADRs.

| ID | Requisito | Prioridade |
| --- | --- | --- |
| RF-01 | Toda tabela analítica é Iceberg (format-version 2 por padrão; v3 por tabela após validar Trino, Spark e PyIceberg) | Must |
| RF-02 | Um único catálogo Iceberg REST (Polaris) é a fonte da verdade para Spark, Trino, Flink, PyIceberg e dbt | Must |
| RF-03 | Organização medallion por catálogo/namespace: `raw`, `bronze`, `silver`, `gold`, mais `sandbox_<time>` | Must |
| RF-04 | Engines obtêm acesso ao storage por credential vending (Prod); nenhuma engine guarda chave estática de storage em Prod | Must |
| RF-05 | Ingestão batch: Spark jobs disparados pelo Airflow, de arquivos (CSV/Parquet/JSON) e JDBC para `raw`/`bronze` | Must |
| RF-06 | Ingestão CDC/streaming: Debezium + Kafka (Strimzi) + Iceberg sink com commits a cada ≤ 5 min | Should |
| RF-07 | Transformações `silver`/`gold` em dbt (Trino ou Spark), com testes dbt obrigatórios no CI | Must |
| RF-08 | SQL interativo via Trino com login OIDC (Keycloak), JDBC e UI | Must |
| RF-09 | Time travel e rollback de tabela via snapshot ID ou timestamp, documentados em runbook | Must |
| RF-10 | Schema e partition evolution sem reescrita de dados | Must |
| RF-11 | Manutenção automática: compaction, `expire_snapshots`, `remove_orphan_files`, `rewrite_manifests` agendados pelo Airflow por tabela | Must |
| RF-12 | Branches e tags Iceberg para publicação write-audit-publish (WAP) em tabelas `gold` | Should |
| RF-13 | Catálogo de negócio no OpenMetadata: descrição, dono, domínio, glossário, tags de classificação (PII, Confidencial) | Must |
| RF-14 | Linhagem de tabela e coluna via OpenLineage (Spark, Airflow, dbt) visível no OpenMetadata | Should |
| RF-15 | Self-service: novo time ganha namespace sandbox, role e quota via PR em `governance/` | Should |
| RF-16 | Acesso de notebooks/Python via PyIceberg com token OIDC do usuário | Could |
| RF-17 | Streaming com Flink escrevendo em Iceberg | Could |
| RF-18 | Dashboards e SQL Lab no Apache Superset, conectado ao Trino com impersonação do usuário logado; dashboards versionados como YAML em bi/superset/ e importados no deploy | Must |
| RF-19 | Console de administração do Polaris (polaris-console) com árvore de objetos, gestão de permissões e acesso efetivo para os papéis Admin, Engenheiro de dados e Somente leitura | Must |

## Governança e segurança

A autorização fica em dois pontos que se complementam: o Polaris decide **quem acessa qual tabela** (para qualquer engine), e o OPA no Trino decide **quais linhas e colunas** cada pessoa vê. As identidades vêm de um só lugar, o Keycloak.

### Identidade e autenticação

| ID | Requisito |
| --- | --- |
| SEG-01 | Keycloak é o único IdP. Realm `lakehouse` com grupos por domínio e papel (`data-eng`, `analyst-<dominio>`, `steward`, `platform-admin`). Pode federar com LDAP/AD ou IdP corporativo |
| SEG-02 | Usuários entram por OIDC em Trino, Superset, Airflow, OpenMetadata, Grafana, Argo CD e OpenBao. Sem usuários locais, exceto break-glass guardado no OpenBao |
| SEG-03 | Serviços usam client credentials OIDC com escopo mínimo. Pods se autenticam no OpenBao via Kubernetes auth (ServiceAccount); em Prod, o acesso a serviços AWS é só via EKS Pod Identity, sem chaves de acesso |
| SEG-04 | Polaris aceita tokens do Keycloak (IdP externo) e mapeia grupos para principal roles |

### Autorização em camadas

| Camada | Mecanismo | Granularidade | Fonte da verdade |
| --- | --- | --- | --- |
| Catálogo | RBAC do Polaris: principal roles → catalog roles → privilégios | Catálogo, namespace, tabela, view | `governance/polaris/*.yaml` |
| Storage | Credential vending com escopo do prefixo da tabela e TTL ≤ 1 h; `allowedLocations` por catálogo | Prefixo de objeto | Configuração do catálogo |
| SQL (Trino) | OPA access control: row filters e column masks em Rego, a partir de tags do OpenMetadata | Linha e coluna | `governance/opa/*.rego` |
| Cluster | Kubernetes RBAC + Argo CD Projects | Namespace / app | Git |

- **SEG-05** Menor privilégio: nenhum grupo humano tem escrita em `gold`; só o service account do pipeline publica, via WAP.
- **SEG-06** Colunas marcadas como PII no OpenMetadata são mascaradas por padrão no Trino; o desmascaramento exige papel explícito.
- **SEG-07** Políticas Rego têm testes (`opa test`) no CI, com casos positivos e negativos por papel.
- **SEG-08** Spark e Flink não aplicam filtros de linha/coluna nativamente. Por isso, só service accounts de pipeline acessam tabelas sensíveis por essas engines; analistas acessam dados sensíveis apenas via Trino.
- **SEG-19** O Superset conecta ao Trino com impersonação: cada query roda como o usuário OIDC logado, então Polaris e OPA aplicam as mesmas regras do SQL direto. O RLS próprio do Superset não é usado, e o service account do Superset só pode impersonar, sem grants de leitura próprios.

### Proteção de dados

- **SEG-09** TLS em todo tráfego, inclusive interno (Polaris, Trino, S3, Postgres); mTLS entre serviços é desejável (Cilium).
- **SEG-10** Criptografia em repouso: SSE-KMS no S3 e RDS/EBS criptografados com KMS em Prod; buckets com versionamento.
- **SEG-11** Segredos só no OpenBao; External Secrets materializa `Secret` Kubernetes. Pre-commit com `gitleaks` bloqueia segredos no Git.
- **SEG-12** Retenção e direito ao esquecimento (LGPD): processo de delete por chave + `expire_snapshots` + `remove_orphan_files` com prazo documentado para remoção física.

### Segurança do cluster e supply chain

- **SEG-13** Pod Security Standards `restricted` em todos os namespaces de dados; exceções listadas e justificadas.
- **SEG-14** NetworkPolicies default-deny por namespace, com liberações explícitas (ex.: Trino → Polaris, Trino → endpoint S3).
- **SEG-15** Imagens assinadas com Cosign e verificadas pelo Kyverno em Prod; scan Trivy no CI bloqueia CVEs críticas com correção disponível.
- **SEG-16** SBOM (Syft) publicado para cada imagem própria.

### Auditoria

- **SEG-17** Logs de auditoria centralizados no Loki com retenção ≥ 1 ano em Prod: eventos do Polaris, query log do Trino (event listener), decisões do OPA, eventos admin do Keycloak e audit log do Kubernetes; em Prod, também o CloudTrail com data events do S3.
- **SEG-18** Painel de governança no Grafana: acessos negados, desmascaramentos de PII e mudanças de grants por dia.

## Console de administração do Polaris (Streamlit)

O `polaris-console` é um app Streamlit leve que mostra o catálogo em árvore e concentra a gestão de permissões do Polaris, com três papéis: Admin, Engenheiro de dados e Somente leitura. O console não tem poder próprio: cada chamada ao Polaris usa o token do usuário logado, então quem decide continua sendo o RBAC do Polaris.

O projeto Polaris tem um [console oficial em React](https://polaris.apache.org/tools/polaris-console/) em desenvolvimento no repositório `polaris-tools`. O console Streamlit se justifica pelo foco em permissões, pelo modo GitOps e por ser Python, a linguagem do restante do time de dados. O console oficial deve ser reavaliado a cada release, num ADR.

### Princípios

- **Leve**: um contêiner stateless, sem banco próprio, até 256 MB de RAM; meta de até 2.000 linhas de Python.
- **Sem privilégio próprio**: o access token do Keycloak do usuário é repassado ao Polaris; o console não guarda credencial de admin.
- **Nunca lê dados**: não pede vended credentials nem mostra linhas; consulta a dados fica no Trino e no Superset.
- **Git como fonte da verdade em Prod**: mudanças de permissão viram alteração em `governance/polaris/*.yaml`; aplicação direta só em Dev.
- **Tudo auditado**: toda escrita gera um evento de auditoria.

### Papéis e capacidades

O papel vem do grupo do usuário no Keycloak: `platform-admin` → Admin, `data-eng` → Engenheiro de dados, qualquer outro grupo autenticado → Somente leitura. O console esconde o que o papel não pode fazer, mas a regra de verdade está nos grants do Polaris para os principal roles correspondentes.

| Capacidade | Admin | Engenheiro de dados | Somente leitura |
| --- | --- | --- | --- |
| Navegar catálogos, namespaces, tabelas e views | ✓ | ✓ | ✓ (só o que o Polaris permite listar) |
| Ver schema, partição, snapshots, propriedades e localização | ✓ | ✓ | ✓ |
| Ver grants de um objeto e quem tem acesso a ele | ✓ | ✓ | ✓ |
| Ver o que um principal pode fazer | ✓ | ✓ | só o próprio |
| Criar e remover namespaces | ✓ | ✓ em `raw`, `bronze`, `silver` e `sandbox_*` | — |
| Editar propriedades de namespace e tabela (dono, descrição, retenção) | ✓ | ✓ | — |
| Criar e editar catálogos (storage, `allowedLocations`) | ✓ | — | — |
| Gerenciar principals, principal roles e catalog roles | ✓ | — | — |
| Conceder e revogar privilégios | ✓ | propõe (gera alteração em YAML) | — |
| Rotacionar credenciais de principal | ✓ | — | — |
| Ver diferenças entre Polaris e Git | ✓ | ✓ | — |

### Funções do MVP

1. **Navegador em árvore** na barra lateral, no estilo pgAdmin e Unity Catalog, com dois ramos: `Catálogos` (catálogo → namespaces aninhados → tabelas e views) e `Segurança` (principals, principal roles, catalog roles). Carrega cada nó sob demanda, tem busca por nome e ícone por tipo de objeto.
2. **Painel de detalhes** com abas: Visão geral, Schema, Snapshots, Propriedades e Permissões. A aba Permissões mostra os grants do objeto e os herdados (catálogo → namespace → tabela), com a origem de cada privilégio.
3. **Gestão de permissões**: matriz catalog role × privilégio, atribuição de catalog role a principal role e de principal role a principal, sempre com prévia da diferença antes de aplicar.
4. **Acesso efetivo**: responde "quem pode ler ou escrever este objeto?" e "o que este principal pode fazer?", percorrendo principal → principal roles → catalog roles → grants.
5. **Administração do catálogo**: criar catálogo com formulário de storage S3 (role ARN, external ID, região, `allowedLocations`); criar e remover namespaces, só vazios e com confirmação digitando o nome.
6. **Diferenças com o Git**: compara o estado do Polaris com `governance/polaris/*.yaml` e lista o que diverge.
7. **Atividade** (Could): últimas ações feitas no console, por usuário e objeto, lidas do Loki.

Fora do escopo: prévia de dados, editor SQL, manutenção de tabelas (fica no Airflow) e gestão de usuários do Keycloak.

### Tela principal

&#91;embedded content: wireframe · tela principal do polaris-console\]

A árvore carrega cada nó sob demanda; ao selecionar um objeto, o painel mostra suas abas, e a aba Permissões indica de onde cada privilégio foi herdado. Os nomes de roles e o usuário são exemplos dos dados de demonstração.

### Arquitetura do console

- **Stack**: Python 3.12, Streamlit, `streamlit-antd-components` (componente `tree`) e `httpx`.
- **Login**: [`st.login()`](https://docs.streamlit.io/develop/concepts/connections/authentication) com o Keycloak (client confidencial `polaris-console`, mapper de audiência para o Polaris, claim `groups`). Usar uma versão do Streamlit que exponha o access token em `st.user.tokens`; se não for possível, trocar por um fluxo OIDC próprio com `authlib` (registrar em ADR).
- **APIs do Polaris**: management (`/api/management/v1`) por um cliente gerado do OpenAPI oficial; catálogo (`/api/catalog/v1`) via PyIceberg `RestCatalog` com o token do usuário e sem pedir credential vending.
- **Cache**: `st.cache_data` por usuário com TTL de 30 s e botão Atualizar.
- **Modo de escrita**: `direct` (Dev) chama a API do Polaris; `gitops` (Prod) gera o patch YAML para revisão e, como Could, abre o PR pela API do Git.
- **Auditoria**: cada escrita gera log JSON (usuário, ação, objeto, antes e depois) no stdout, coletado pelo Loki. Segredos de principal são mostrados uma única vez e nunca registrados.
- **Deploy**: chart próprio `gitops/charts/polaris-console`, 1 réplica em Dev e 2 em Prod, atrás do Envoy Gateway com TLS; NetworkPolicy liberando só Polaris e Keycloak; PSS `restricted` com sistema de arquivos somente leitura.
- **Testes**: unitários do cálculo de acesso efetivo e do gerador de YAML; integração em Kind com os três usuários de demonstração.

```
apps/polaris-console/
├── app.py                      # login, papel e navegação
├── pages/                      # explorer, permissions, access, catalogs, drift, activity
├── polaris/                    # management.py, catalog.py, effective_access.py
├── gitops/yaml_patch.py        # gera alterações em governance/polaris/
├── auth.py                     # grupos do Keycloak -> papel
├── audit.py
├── tests/
└── Dockerfile
```

## Requisitos não funcionais e observabilidade

As metas abaixo valem para Prod; em Dev, só RNF-06, RNF-07 e RNF-08 são verificados.

| ID | Requisito | Meta |
| --- | --- | --- |
| RNF-01 | Disponibilidade do catálogo (Polaris) e do Trino coordinator | ≥ 99,5% / mês |
| RNF-02 | Latência de `loadTable` no Polaris | p95 ≤ 200 ms |
| RNF-03 | RPO / RTO dos metadados (Postgres do Polaris) | RPO ≤ 5 min / RTO ≤ 1 h |
| RNF-04 | RPO / RTO dos dados (objetos) | RPO ≤ 24 h (replicação ou backup de bucket) / RTO ≤ 4 h |
| RNF-05 | Escalabilidade de leitura | Workers Trino com HPA/KEDA por fila de queries |
| RNF-06 | Reprodutibilidade | `make up && make demo` do zero passa sem intervenção manual |
| RNF-07 | Tempo de `make up PROFILE=min` | ≤ 15 min |
| RNF-08 | Smoke test no CI | Verde em todo PR |
| RNF-09 | Upgrade de componente | Via PR alterando `versions.lock.yaml`, sem downtime para Polaris e Keycloak |
| RNF-10 | Arquivos pequenos | Tamanho médio de arquivo de dados ≥ 128 MB em tabelas `silver`/`gold` após compaction |
| RNF-11 | Perfil min cabe no runner padrão do GitHub para repositórios públicos | ≤ 12 GB de RAM e ≤ 10 GB de imagens no nó (runner: 4 vCPU, 16 GB, 14 GB de disco) |

### Observabilidade

- **Métricas**: kube-prometheus-stack com ServiceMonitors para Polaris (Quarkus/Micrometer), Trino (JMX exporter), Spark (PrometheusServlet), Airflow e Superset (StatsD exporter), Keycloak, CNPG (Dev) e, em Prod, S3 e RDS via CloudWatch (exporter YACE).
- **Logs**: Loki com Promtail/Alloy; logs em JSON com `trace_id` quando disponível.
- **Traces**: OpenTelemetry Collector → Tempo; Polaris e Trino com OTel habilitado.
- **Saúde das tabelas**: job que lê as metadata tables do Iceberg (`$files`, `$snapshots`, `$manifests`) e exporta métricas: número de arquivos, tamanho médio, idade do snapshot mais antigo, delete files pendentes.
- **Dashboards obrigatórios**: Plataforma (saúde dos componentes), Catálogo (latência, erros, commits/min), Trino (queries, filas, memória), Tabelas (saúde Iceberg), Governança (SEG-18).
- **Alertas mínimos**: Polaris ou Trino indisponível, falha de `AssumeRole` no credential vending, erros 5xx ou throttling do S3, RDS com pouco espaço ou failover, certificado expira em < 14 dias, falha de DAG de manutenção, drift detectado.

### Backup e recuperação

- Postgres em Prod no RDS com PITR e snapshots, restore testado mensalmente.
- Velero para recursos Kubernetes e PVs que não sejam de dados.
- Buckets Iceberg com versionamento e lifecycle; S3 Cross-Region Replication para uma segunda região é opcional (questão em aberto).
- Runbook de restore do catálogo validado: restaurar Postgres e confirmar que `metadata-location` de cada tabela aponta para arquivos existentes.

## Plano de implementação e gates

A implementação tem 10 fases e dois gates. O **gate mínimo** (F0 a F5) entrega a demonstração da tese: lakehouse com segurança e governança de ponta a ponta no perfil `min`. O **gate completo** (F6 a F9) acrescenta pipelines, metadados, operação, hardening e os módulos AWS de referência no perfil `full`.

&#91;embedded content: roadmap · 10 fases, 2 gates\]

Cada fase só começa com os critérios de aceite da anterior verdes. Um gate passa quando `make demo` executa todos os cenários do perfil sem falha, no CI.

### Roteiro de demonstração

O roteiro fica em `demo/` e usa dados sintéticos com PII fictícia (CPF, e-mail, telefone). Cada cenário é um teste automatizado com resultado esperado e um passo manual equivalente para apresentação ao vivo.

**Gate mínimo (perfil `min`)**

1. **Ingestão governada**: um job Spark rodando como `svc-pipeline` grava clientes e pedidos em `bronze` e `silver` pelo Polaris.
2. **Uma cópia, várias engines**: a mesma tabela é lida no Trino e no PyIceberg; um time travel volta ao snapshot anterior.
3. **Login único**: o analista entra no Superset pelo Keycloak; o query log do Trino mostra a consulta com o usuário dele, não com uma conta de serviço.
4. **Máscara e filtro**: o analista vê CPF mascarado e só as linhas do seu domínio; o steward vê os mesmos dados em claro.
5. **Negação no catálogo**: o analista recebe 403 do Polaris ao ler `raw` e é negado ao tentar escrever em `gold`.
6. **Storage fechado**: os pods das engines não têm chave de storage e o bucket rejeita acesso anônimo; só o Polaris tem as chaves do SeaweedFS.
7. **Auditoria**: o painel de governança no Grafana mostra login, negações e acessos a PII dos cenários 3 a 6.

**Gate completo (perfil `full`, acrescenta)**

8. **Pipeline orquestrado**: um DAG do Airflow consome CDC do Debezium, roda dbt e publica em `gold` via WAP; um teste dbt quebrado bloqueia a publicação.
9. **Linhagem**: o OpenMetadata mostra a linhagem coluna a coluna da tabela de origem até o dashboard do Superset.
10. **Governança dirigida por metadados**: o steward marca uma coluna nova como PII no OpenMetadata e, em até 5 minutos, o OPA passa a mascará-la sem novo deploy.
11. **Operação**: compaction e `expire_snapshots` rodam agendados, uma tabela volta por rollback e o Postgres do Polaris é restaurado do backup do CNPG no SeaweedFS, tudo no Kind.

### F0 · Repositório e tooling

- [ ] Estrutura de diretórios, `Makefile` com `PROFILE` e `ENV`, `.mise.toml`, `versions.lock.yaml`, `CLAUDE.md`, `docs/adr/0001-stack.md`
- [ ] Pre-commit: `tofu fmt`, `tflint`, `gitleaks`, `yamllint`, `kubeconform`, `opa fmt`
- [ ] CI com lint, testes e o job do gate mínimo (ainda vazio)

**Aceite:** `make lint` passa; CI roda em PR.

### F1 · Cluster e base

- [ ] Módulo `kind-cluster` (registro local, `disableDefaultCNI`, workers conforme o perfil)
- [ ] Stack `bootstrap`: Cilium, cert-manager com CA de Dev, Envoy Gateway, Argo CD e app-of-apps
- [ ] `gitops/profiles/{min,full}.yaml` controlando quais ApplicationSets são ligados
- [ ] Namespaces com labels PSA `restricted` e NetworkPolicy default-deny

**Aceite:** `make up PROFILE=min` cria o cluster; Argo CD acessível em HTTPS e todas as apps `Synced/Healthy`; `tofu test` dos módulos passa.

### F2 · Identidade e dados base

- [ ] SeaweedFS com buckets `lakehouse-dev` versionados; interface de outputs (endpoint, região, bucket) igual à do módulo S3 de Prod
- [ ] Operador CNPG e bancos para Polaris, Keycloak e Superset
- [ ] OpenBao + External Secrets Operator; nenhum segredo em values
- [ ] Keycloak via stack `config`: realm `lakehouse`, grupos (`analyst-vendas`, `steward`, `data-eng`, `platform-admin`), clients OIDC e usuários de demonstração

**Aceite:** login OIDC no Argo CD; `git grep` não encontra segredos; upload/download no bucket a partir de um pod de teste.

### F3 · Catálogo Apache Polaris

- [ ] Polaris pelo chart Helm oficial, persistência em Postgres, Keycloak como IdP externo
- [ ] Chart `polaris-bootstrap`: catálogo `lakehouse`, namespaces `raw`/`bronze`/`silver`/`gold`, principal roles, catalog roles e grants a partir de `governance/polaris/*.yaml`
- [ ] Smoke com PyIceberg: criar, gravar, ler, time travel

**Aceite:** smoke PyIceberg passa; usuário sem grant recebe 403.

### F4 · Engines

- [ ] Trino com catálogo Iceberg REST (OAuth2, `vended-credentials-enabled`), login OIDC de usuários e event listener de auditoria
- [ ] Spark Kubernetes Operator com imagem Spark 4.1 e runtime Iceberg fixado; job de ingestão do cenário 1

**Aceite:** cenários 1 e 2 passam.

### F5 · Governança essencial

- [ ] OPA no Trino com row filters e column masks em `governance/opa/`, com `opa test`
- [ ] Superset com OIDC, Valkey, conexão Trino com impersonação e dashboard de demonstração importado de `bi/superset/`
- [ ] `polaris-console` (Streamlit) com login OIDC, árvore, abas de detalhe, acesso efetivo e modo de escrita `direct`; usuários de demonstração para os três papéis
- [ ] Prometheus, Grafana e Loki com coleta dos logs de auditoria (Polaris, Trino, OPA, Keycloak) e o painel de governança
- [ ] `make demo` com os cenários 1 a 7

**Aceite — gate mínimo:** `make up PROFILE=min && make demo` verde no CI em ≤ 15 min de subida; o polaris-console mostra a árvore e o acesso efetivo corretos para os três papéis.

### F6 · Pipelines

- [ ] Airflow 3 com OIDC, DAGs em git-sync e provider OpenLineage
- [ ] Projeto dbt (`dbt-trino`) com modelos `silver`/`gold` e testes
- [ ] Strimzi + Debezium + Iceberg sink a partir de um Postgres de exemplo

**Aceite:** cenário 8 passa.

### F7 · Metadados e linhagem

- [ ] OpenMetadata com conectores Trino, Iceberg e Superset; ingestão OpenLineage; glossário e tags PII
- [ ] Job de sincronização: tags de classificação do OpenMetadata viram bundle de dados do OPA

**Aceite:** cenários 9 e 10 passam.

### F8 · Operação

- [ ] Tempo, OpenTelemetry Collector, dashboards e alertas da seção de RNF
- [ ] DAGs de manutenção Iceberg por tabela e exportador de saúde das tabelas
- [ ] Velero e runbooks de restore e rollback

**Aceite:** alertas disparam num teste de caos (matar o Polaris); rollback de tabela documentado e testado em Kind.

### F9 · Hardening e referência AWS

- [ ] Kyverno em `Enforce` no perfil `full`, com verificação de assinatura Cosign das imagens próprias; Trivy bloqueando no CI; SBOM
- [ ] Módulos `aws-*` e stack `infra/envs/prod/aws` como referência, validados com `tofu validate`, `tflint`, `trivy config` e `tofu test` usando `mock_provider` (sem credenciais e sem `apply`)
- [ ] Values `prod` de referência para todos os apps (S3 com credential vending, RDS, OpenBao com auto-unseal no KMS), verificados com `helm template` + `kubeconform`
- [ ] Guia `docs/aws.md` com a seção Referência AWS deste PRD e o checklist para quem implantar

**Aceite — gate completo:** `make gate-full` (perfil `full` em Kind + cenários 1 a 11) verde numa máquina de 32 GB, e validação estática dos módulos AWS verde no CI.

## Publicação no GitHub

O repositório é o produto: precisa funcionar para um desconhecido que clona e roda `make up PROFILE=min && make demo` sem falar com ninguém.

### Arquivos obrigatórios

| Arquivo | Conteúdo |
| --- | --- |
| `README.md` | O que a PoC prova, diagrama de arquitetura, pré-requisitos, quickstart do perfil `min`, os 11 cenários e GIF da demo |
| `LICENSE` | Apache 2.0 |
| `docs/` | Este PRD, ADRs, guia de referência para AWS (não testado), runbooks e roteiro de apresentação ao vivo |
| `CONTRIBUTING.md` | Como rodar lint, testes e os gates localmente; padrão de commits |
| `SECURITY.md` | Como reportar vulnerabilidades; aviso de que as credenciais de demo não são para uso real |
| `CODE_OF_CONDUCT.md` | Contributor Covenant |
| `.github/` | Workflows, templates de issue e PR, Renovate ou Dependabot |

### Workflows do GitHub Actions

| Workflow | Gatilho | O que faz |
| --- | --- | --- |
| `lint.yml` | PR e push | Pre-commit, `tofu validate`, `tflint`, `opa test`, `trivy config`, testes do `polaris-console` |
| `gate-min.yml` | PR e push | Sobe o perfil `min` em Kind e roda `make demo` (cenários 1 a 7) no runner padrão (4 vCPU, 16 GB de RAM, 14 GB de disco) |
| `gate-full.yml` | Manual e noturno, só em runner self-hosted (opcional) | Perfil `full` em Kind, cenários 1 a 11 (exige 8 vCPU e 32 GB; sem runner próprio, o mantenedor roda make gate-full antes da release) |
| `images.yml` | Tag de release | Build multi-arch das imagens próprias (`polaris-console`, Spark), assinatura Cosign, SBOM, publicação no GHCR |

### Segurança de um repositório público

- Nenhuma senha fixa: as credenciais dos usuários de demonstração são geradas no bootstrap, guardadas no OpenBao e exibidas por `make credentials`.
- Nenhum secret de nuvem no repositório ou nos workflows; PRs de forks rodam os mesmos testes sem acesso a secrets.
- Proteção da branch principal, revisão obrigatória, secret scanning e push protection ativos.
- Releases versionadas (SemVer) com changelog; cada release passou pelos dois gates.

## Implementação com o Claude Code

O projeto é implementado pelo Claude Code, uma fase por sessão, numa branch própria que termina em PR. O Claude apresenta um plano antes de editar, e uma fase só fecha com os testes verdes no Kind. Nada roda na AWS: os módulos AWS são validados só estaticamente.

### Pré-requisitos da máquina

| Item | Perfil `min` | Perfil `full` |
| --- | --- | --- |
| RAM do host (estimado) | 16 GB | 32 GB |
| CPU | 4 a 6 vCPU | 8 a 10 vCPU |
| Disco livre (estimado) | 40 GB | 80 GB |
| Ferramentas | Docker, `mise` (instala `tofu`, `kind`, `kubectl`, `helm` e o resto), `git`, `gh`, Claude Code | Iguais |

### Configuração do Claude Code no repositório

Tudo em `.claude/` é versionado, então qualquer fork recebe a mesma configuração. [Skills](https://code.claude.com/docs/en/skills.md) viram comandos pelo nome da pasta, [subagents](https://code.claude.com/docs/en/sub-agents.md) são arquivos Markdown em `.claude/agents/` e [hooks](https://code.claude.com/docs/en/hooks-guide.md) ficam em `.claude/settings.json`.

```
CLAUDE.md                          # contexto curto e regras inegociáveis
.claude/
├── settings.json                  # permissões e hooks do projeto
├── rules/                         # regras detalhadas por área
│   ├── opentofu.md
│   ├── kubernetes.md
│   └── security.md
├── agents/
│   ├── test-runner.md             # sobe o Kind, roda testes e resume falhas
│   ├── k8s-reviewer.md            # revisa manifests e values (só leitura)
│   └── security-reviewer.md       # revisa segredos, grants, Rego e NetworkPolicy (só leitura)
├── skills/
│   ├── implement-phase/SKILL.md   # /implement-phase F3
│   ├── verify-phase/SKILL.md      # /verify-phase F3
│   ├── add-component/SKILL.md     # /add-component trino
│   └── demo-scenario/SKILL.md     # /demo-scenario 4
└── hooks/
    ├── guard-commands.sh
    ├── guard-files.sh
    ├── format-changed.sh
    └── reinject-status.sh
```

### Hooks

Os hooks tornam as regras determinísticas em vez de depender do modelo lembrar delas. Um hook `PreToolUse` que sai com código 2 bloqueia a chamada e devolve o motivo ao Claude.

| Evento | Matcher | Script | Efeito |
| --- | --- | --- | --- |
| `PreToolUse` | `Bash` | `guard-commands.sh` | Bloqueia `kubectl`, `helm` e `argocd` fora do contexto `kind-lakehouse`; `tofu apply` fora de `infra/envs/dev`; qualquer comando `aws`; `git push --force`; `rm -rf` fora do repositório |
| `PreToolUse` | `Edit\|Write` | `guard-files.sh` | Bloqueia escrita em `*.tfstate`, `.env` e kubeconfig, e conteúdo que o `gitleaks` marque como segredo |
| `PostToolUse` | `Edit\|Write` | `format-changed.sh` | Formata o arquivo alterado: `tofu fmt`, `ruff format`, `prettier` (YAML e JSON), `opa fmt` |
| `Stop` | — | `make lint-fast` | Se o lint estático falhar, o Claude recebe o erro e corrige antes de encerrar |
| `SessionStart` | `compact` | `reinject-status.sh` | Depois de uma compactação, reinjeta a fase atual e o `docs/STATUS.md` |

### Permissões

Exemplo de `.claude/settings.json` (conferir a sintaxe na doc da versão do Claude Code usada):

```json
{
  "permissions": {
    "allow": [
      "Bash(make:*)",
      "Bash(kind:*)",
      "Bash(kubectl --context kind-lakehouse:*)",
      "Bash(helm template:*)",
      "Bash(helm lint:*)",
      "Bash(tofu fmt:*)",
      "Bash(tofu validate:*)",
      "Bash(tofu test:*)",
      "Bash(opa test:*)",
      "Bash(pytest:*)",
      "Bash(git status)",
      "Bash(git diff:*)",
      "Bash(git add:*)",
      "Bash(git commit:*)",
      "Bash(gh pr create:*)",
      "WebFetch(domain:polaris.apache.org)",
      "WebFetch(domain:iceberg.apache.org)",
      "WebFetch(domain:trino.io)"
    ],
    "deny": [
      "Bash(aws:*)",
      "Bash(git push --force:*)",
      "Read(./.env)"
    ]
  }
}
```

### Subagents

| Subagent | Ferramentas | Quando usar |
| --- | --- | --- |
| `test-runner` | Bash, Read, Grep | Depois de implementar: roda `make up`, testes e cenários, coleta logs dos pods com falha e devolve um resumo curto, poupando o contexto principal |
| `k8s-reviewer` | Read, Grep, Glob | Antes do PR: PSS `restricted`, requests e limits, probes, NetworkPolicy, versões fixadas |
| `security-reviewer` | Read, Grep, Glob | Antes do PR: segredos, grants do Polaris, políticas Rego, RBAC, imagens sem assinatura |

### Skills (comandos)

| Comando | O que faz |
| --- | --- |
| `/implement-phase <fase>` | Lê a fase no PRD, o `docs/STATUS.md` e os ADRs; propõe o plano (arquivos, versões a fixar, testes, riscos); depois da aprovação, implementa e chama `/verify-phase` |
| `/verify-phase <fase>` | Delega ao `test-runner` os testes da fase e os cenários já disponíveis; atualiza o `docs/STATUS.md` |
| `/add-component <nome>` | Checklist de componente novo: versão em `versions.lock.yaml`, chart, values `base`/`dev`/`prod`, NetworkPolicy, ServiceMonitor, perfis, teste de integração, linha no README |
| `/demo-scenario <n>` | Cria ou ajusta um cenário em `demo/`, com teste automatizado e passo manual para apresentação |

### Ciclo de uma fase

1. Criar a branch (`git switch -c fase/F3-catalogo`) e abrir o Claude Code na raiz do repositório.
2. Rodar `/implement-phase F3` em plan mode. O Claude lê a fase e devolve o plano; você revisa e aprova.
3. O Claude implementa. Os hooks formatam e bloqueiam o que é proibido; antes de configurar um componente, ele consulta a doc oficial da versão fixada.
4. `/verify-phase F3`: o `test-runner` roda `make lint test`, `make up PROFILE=min`, os testes de integração e os cenários já disponíveis.
5. `k8s-reviewer` e `security-reviewer` revisam em paralelo; cada achado vira correção ou issue.
6. O Claude atualiza `docs/STATUS.md` e `CHANGELOG.md`, faz commits no padrão Conventional Commits e abre o PR com `gh pr create`, incluindo o checklist de aceite. O CI roda lint e gate mínimo.
7. Revisão humana e merge. A próxima fase começa numa sessão limpa (`/clear`).

### Roteiro por fase

| Fase | Foco da sessão | Pronto quando |
| --- | --- | --- |
| F0 | Esqueleto, `Makefile` com alvos que falham com mensagem clara, `.claude/` completo, CI de lint | `make lint` verde e CI rodando em PR |
| F1 | Kind, Cilium, cert-manager, Envoy Gateway, Argo CD e perfis | `make up PROFILE=min` cria o cluster com todas as apps `Healthy` |
| F2 | SeaweedFS, CNPG, OpenBao + ESO, Keycloak e usuários de demonstração | Login OIDC no Argo CD; `make credentials` mostra as senhas geradas |
| F3 | Polaris, chart `polaris-bootstrap`, smoke com PyIceberg | Smoke verde; usuário sem grant recebe 403 |
| F4 | Trino e Spark | Cenários 1 e 2 |
| F5 | OPA, Superset, `polaris-console`, auditoria e `make demo` | Gate mínimo: cenários 1 a 7 no CI |
| F6 | Airflow, dbt, Strimzi + Debezium | Cenário 8 |
| F7 | OpenMetadata, OpenLineage, sincronização de tags para o OPA | Cenários 9 e 10 |
| F8 | Observabilidade completa, manutenção de tabelas, backups | Cenário 11 |
| F9 | Kyverno `Enforce`, Cosign, SBOM, módulos AWS validados estaticamente | Gate completo: `make gate-full` verde |

### Estratégia de testes (somente Kind)

| Camada | Ferramentas | Onde roda |
| --- | --- | --- |
| Estática | `tofu fmt`/`validate`, `tflint`, `trivy config`, `kubeconform`, `helm lint`, `yamllint`, `ruff`, `gitleaks` | Hook `Stop`, pre-commit e CI de lint |
| Unidade | `tofu test` (módulos Kind e AWS com `mock_provider`), `pytest` (console, gerador de dados, sincronização de tags), `opa test`, `helm unittest`, `kyverno test` | CI de lint |
| Integração | `pytest` contra o Kind: Keycloak emite tokens, Polaris aplica grants, Trino aceita OIDC, Superset impersona, console mostra a árvore certa por papel | Gate mínimo e gate completo |
| Ponta a ponta | `make demo` (cenários 1 a 11) e Playwright para o login no Superset e no console | Gate mínimo (1 a 7) no CI; gate completo (1 a 11) com `make gate-full` |

- O CI usa os mesmos alvos `make` que o desenvolvedor roda localmente.
- No CI, cada execução cria um cluster Kind novo; localmente, `make reset-data` recria só os dados de demonstração.
- Imagens são carregadas no registro local do Kind para não baixar tudo a cada execução.

### CLAUDE.md

```markdown
# CLAUDE.md — Lakehouse PoC

## Contexto
Prova de conceito pública do Unified Lakehouse open source com segurança e governança de ponta a ponta.
Requisitos em docs/PRD.md (RF-, SEG-, RNF-; cenários 1 a 11). Estado em docs/STATUS.md.
Perfis: min (gate mínimo, F0–F5) e full (gate completo, F6–F9). Uma fase por sessão.
Regras detalhadas: @.claude/rules/opentofu.md @.claude/rules/kubernetes.md @.claude/rules/security.md

## Decisões fechadas (só mudam com ADR)
- Apache Iceberg + Apache Polaris. Kind + SeaweedFS + CNPG. Nunca MinIO, nunca Bitnami.
- Testes só no Kind. Módulos AWS são referência: validate, tflint e tofu test com mock_provider. Nunca apply.

## Regras
- Somente software com licença OSI; versões fixadas em versions.lock.yaml.
- Nenhum segredo no Git: OpenBao + ExternalSecret; credenciais de demo geradas no bootstrap.
- kubectl/helm só com --context kind-lakehouse.
- Componente novo: /add-component. Perfil min só cresce com ADR (RNF-11).
- Todo Pod: PSS restricted, requests/limits, probes. Todo namespace: NetworkPolicy default-deny.
- Antes de configurar um componente, ler a doc oficial da versão fixada.

## Fluxo
/implement-phase <fase> → aprovação do plano → implementação → /verify-phase <fase> → revisores → PR.
Commits: Conventional Commits citando IDs, ex.: "feat(polaris): grants por domínio [SEG-04]".
Decisão fora do PRD vira docs/adr/NNNN-titulo.md.

## Comandos
make up|down|demo|gate-full|lint|lint-fast|test|credentials|reset-data PROFILE=min|full
```

### Riscos

| Risco | Impacto | Mitigação |
| --- | --- | --- |
| Perfil `full` pesado demais para Kind em laptop | Demo completa lenta ou instável | Gate completo roda com make gate-full em máquina de 32 GB antes de cada release; em laptop, só o perfil `min` é obrigatório |
| Credential vending não testado em Dev (SeaweedFS sem STS) | Falhas de IAM só aparecem na AWS | Fora do escopo de testes; o guia AWS coloca essa validação no checklist de quem implantar; alerta de falha de `AssumeRole` |
| Spark e Flink sem filtros de linha/coluna | Vazamento de dados sensíveis | SEG-08: só service accounts de pipeline em tabelas sensíveis |
| Divergência de suporte a Iceberg v3 entre engines | Tabelas ilegíveis por alguma engine | v2 como padrão; v3 só com teste de compatibilidade |
| Polaris e OpenMetadata com modelos de permissão separados | Políticas inconsistentes | Git como fonte única; sincronização tags → OPA (cenário 10) |
| Perfil full não cabe no runner gratuito do GitHub (4 vCPU, 16 GB, 14 GB de disco) | Gasto sem controle | make gate-full local antes de cada release; runner self-hosted opcional; RNF-11 limita o perfil min |
| Projetos jovens (Spark operator, Superset operator) | Breaking changes | Fixar versões, ADR para cada troca, upgrades via PR |

### Premissas da prova de conceito

- **Repositório público** no GitHub, licença Apache 2.0. Quem clonar sobe o gate mínimo só com Docker, Kind e `mise`.
- **Dados sintéticos**, gerados por script com seed fixa; nenhum dado real no repositório ou nas demos.
- **Identidade local**: Keycloak com usuários de demonstração (admin, engenheiro, analista, steward) criados no bootstrap; sem federação com IdP corporativo.
- **AWS fora dos testes**: o projeto entrega módulos OpenTofu e um guia de referência, validados só estaticamente. Implantar na AWS, escolher região e arcar com o custo são decisões de quem fizer fork.
- **CI no GitHub Actions**.
- **Sem requisito regulatório específico**: os controles de LGPD (máscara de PII, remoção por chave) aparecem como demonstração, não como conformidade.
- **Sem promessa de desempenho**: o sizing da seção AWS é um ponto de partida.
