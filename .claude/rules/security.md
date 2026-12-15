# Regras de segurança e governança

## Segredos
- Nenhum segredo no Git, em values, em manifests ou em variáveis de workflow. Segredos vivem no OpenBao; `ExternalSecret` materializa o `Secret` Kubernetes.
- Credenciais de demonstração são geradas no bootstrap, guardadas no OpenBao e mostradas por `make credentials`. Nunca fixe uma senha, nem "de exemplo".
- O `gitleaks` roda no pre-commit, no CI e no hook `guard-files.sh`. Falso positivo vai para `.gitleaks.toml` com justificativa no PR.

## Identidade (SEG-01 a SEG-04)
- Keycloak é o único IdP (realm `lakehouse`). Nada de usuário local, exceto break-glass guardado no OpenBao.
- Serviços usam client credentials com escopo mínimo. Pods se autenticam no OpenBao via Kubernetes auth.
- Polaris aceita tokens do Keycloak e mapeia grupos para principal roles.

## Autorização
- Tabela: RBAC do Polaris, declarado em `governance/polaris/*.yaml`. Nenhum grant é aplicado à mão fora de Dev.
- Linha e coluna: OPA no Trino, em `governance/opa/*.rego`. Toda política tem `opa test` com casos positivos e negativos por papel (SEG-07).
- Colunas com tag PII no OpenMetadata são mascaradas por padrão; desmascarar exige papel explícito (SEG-06).
- Nenhum grupo humano escreve em `gold`; só o service account de pipeline, via WAP (SEG-05).
- Spark e Flink não aplicam filtros de linha/coluna: só service accounts de pipeline leem tabelas sensíveis por eles (SEG-08).
- Superset → Trino sempre com impersonação do usuário OIDC; o RLS do Superset não é usado e o SA do Superset não tem grants de leitura (SEG-19).

## Storage
- Engines (Trino, Spark, Superset, Airflow, polaris-console) **nunca** recebem credencial de storage. Só o Polaris tem acesso, e entrega credenciais com escopo do prefixo da tabela (cenário 6).
- Dev: SeaweedFS com STS (ADR 0004): o Polaris assume a role do catálogo e entrega credenciais com escopo do prefixo e TTL ≤ 1 h; a chave estática que chama o STS fica só no Polaris. Prod: STS, TTL ≤ 1 h, `allowedLocations` por catálogo.
- Bucket rejeita acesso anônimo.

## Cluster e supply chain
- PSS `restricted` e NetworkPolicy default-deny (ver `kubernetes.md`). Kyverno em `Audit` no `min` e `Enforce` no `full`.
- Imagens próprias: scan Trivy (bloqueia CRITICAL com correção), SBOM (Syft) e assinatura Cosign.
- Só software com licença aprovada pela OSI.

## Auditoria (SEG-17, SEG-18)
- Eventos do Polaris, query log do Trino, decisões do OPA, eventos admin do Keycloak e audit log do Kubernetes vão para o Loki.
- Toda escrita do polaris-console gera log JSON (usuário, ação, objeto, antes/depois). Segredos de principal nunca são logados.

## AWS
- Nenhum comando `aws` e nenhum `apply` em Prod. Módulos `aws-*` são referência validada estaticamente.
- Em Prod, pods acessam a AWS só por EKS Pod Identity; nenhuma chave de acesso IAM.
