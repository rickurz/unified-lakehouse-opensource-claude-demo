# 0001. Stack base do Unified Lakehouse

- Status: aceita
- Data: 2026-12-10
- Fase: F0
- Requisitos: RF-01, RF-02, RF-04, RNF-06, RNF-11

## Contexto

O PRD (`docs/PRD.md`) define uma prova de conceito pública de lakehouse 100% open source, com segurança e governança de ponta a ponta, que sobe em Kind e traz uma referência para AWS. Este ADR registra as decisões fechadas que dão forma ao repositório. Mudar qualquer uma delas exige um novo ADR que substitua este.

## Decisão

1. **Formato de tabela: Apache Iceberg**, format-version 2 por padrão; v3 só por tabela, depois de validar Trino, Spark e PyIceberg. Delta Lake e Hudi estão fora do escopo.
2. **Catálogo: Apache Polaris** como catálogo Iceberg REST único (RF-02), com RBAC e credential vending. Nenhuma engine acessa o storage com credencial própria (RF-04).
3. **Ambiente de teste: Kind**, com dois perfis: `min` (gate mínimo, cenários 1–7, cabe no runner padrão do GitHub, RNF-11) e `full` (gate completo, cenários 1–11, 32 GB).
4. **Storage e Postgres em Dev: SeaweedFS e CloudNativePG.** O MinIO Community Edition foi arquivado em fev/2026; o SeaweedFS não tem STS, então o Polaris usa `stsUnavailable: true` e é o único com as chaves estáticas, só em Dev.
5. **Prod de referência: AWS (EKS, S3, RDS, KMS) só como infraestrutura.** Os módulos são validados estaticamente (`tofu validate`, `tflint`, `trivy config`, `tofu test` com `mock_provider`). O projeto nunca roda `apply` nem comandos na AWS.
6. **Imagens upstream oficiais, nunca Bitnami** (catálogo gratuito encerrado pela Broadcom).
7. **Só software com licença aprovada pela OSI.**
8. **IaC e GitOps:** OpenTofu cria o cluster, o bootstrap e a configuração lógica; o Argo CD instala e reconcilia as aplicações (camada 2), com detecção de drift contínua.
9. **Versões fixadas:** ferramentas em `.mise.toml`, charts e imagens em `versions.lock.yaml`. Cada componente é fixado na fase que o introduz, na última patch estável, nunca abaixo do piso do PRD.
10. **Hooks do Claude Code como regras determinísticas:** `.claude/hooks/` bloqueia comandos e escritas proibidos e formata arquivos; os hooks têm testes próprios (`tests/hooks/run.sh`).

## Alternativas consideradas

- **Catálogo Nessie, Unity Catalog OSS ou Gravitino:** o Polaris é top-level da ASF, tem chart Helm oficial e credential vending nativo com STS; todas as engines falam Iceberg REST, então o catálogo não acopla a nenhuma engine.
- **MinIO em Dev:** arquivado; sem manutenção de segurança.
- **Ceph/Garage em Dev:** mais pesados ou sem ganho de STS para o Kind; o SeaweedFS é leve.
- **DataHub no lugar do OpenMetadata:** equivalente (também consome OpenLineage); o OpenMetadata é o padrão do PRD.
- **OpenTofu gerenciando todos os releases Helm:** `tofu apply` com dezenas de releases fica lento e sem detecção de drift contínua; por isso a camada 2 fica com o Argo CD.

## Consequências

- O credential vending com STS não é testado em Dev; a validação fica no checklist de quem implantar na AWS.
- Spark e Flink não aplicam filtros de linha/coluna; o acesso deles a tabelas sensíveis fica restrito a service accounts de pipeline (SEG-08).
- O perfil `min` tem orçamento fixo de recursos; qualquer componente novo nele exige ADR.
- O console oficial do Polaris (React, `polaris-tools`) deve ser reavaliado a cada release, num ADR, frente ao `polaris-console` em Streamlit.
