# 0004. Catálogo Apache Polaris com credential vending real (STS do SeaweedFS)

- Status: aceita
- Data: 2026-12-15
- Fase: F3
- Requisitos: RF-01, RF-02, RF-09, RF-16, SEG-03, SEG-04, SEG-05, SEG-09, SEG-10, SEG-11, RNF-11; cenários 5 e 6
- Revoga: ADR 0001, item 4 (só a parte "sem STS, `stsUnavailable: true`"); ADR 0003, item 8 (identidade estática como acesso de leitura do Polaris)

## Contexto

A F3 implanta o Apache Polaris como catálogo Iceberg REST único. O PRD e o CLAUDE.md fixavam, para Dev, `stsUnavailable: true`: o SeaweedFS não tinha STS, então o Polaris entregaria aos clientes as próprias chaves estáticas, sem escopo de tabela nem expiração. O cenário 6 ("a engine não tem credencial de storage; recebe do catálogo uma credencial com escopo do prefixo da tabela") ficaria demonstrado só em parte.

O SeaweedFS 4.57 (já fixado na F2) tem um serviço STS com `AssumeRole` assinado por SigV4, trust policy por role e `Policy` de sessão. O Polaris 1.9.1, quando `stsUnavailable` não é `true`, chama `AssumeRole` com uma session policy limitada aos prefixos da tabela e duração `STORAGE_CREDENTIAL_DURATION_SECONDS` (padrão 3600 s). O usuário aprovou usar esse caminho no Kind.

## Decisão

1. **Credential vending real em Dev.** O módulo `seaweedfs-storage` gera a configuração IAM do SeaweedFS (`-s3.iam.config`), com `defaultEffect: Deny`, a chave de assinatura dos tokens de sessão (`random_bytes`) e uma role `polaris-catalog-lakehouse`. A trust policy da role só aceita a identidade do Polaris. A policy anexada só alcança `s3://lakehouse-dev/lakehouse/*`: Get, Put e Delete de objetos, `ListBucket` com condição de prefixo e `GetBucketLocation`. A sessão dura no máximo 1 h (validação de 900 a 3600 s). O catálogo `lakehouse` usa `roleArn` e `stsEndpoint`, sem `stsUnavailable`. A interface de outputs do módulo cresce com `sts_endpoint`, `sts_role_arn` e `session_duration`; o módulo S3 de Prod terá a mesma interface na F9. Se o STS do SeaweedFS falhar no Kind, o plano é subir para a menor versão que funcione; se nenhuma funcionar, a decisão volta ao usuário antes de recorrer a `stsUnavailable: true`.
2. **Autenticação `mixed`.** Usuários e serviços entram com tokens do Keycloak (realm `lakehouse`, audiência `polaris`). O `preferred_username` vira o principal e os grupos conhecidos viram `PRINCIPAL_ROLE:<grupo>`. Só o principal interno `root` usa autenticação própria do Polaris, e só o bootstrap do realm e o job de governança o usam. Os principals humanos e de serviço precisam existir no Polaris com as roles atribuídas (`governance/polaris/principals.yaml`). O Polaris recusa token com role não atribuída (fail-closed), então um grupo novo no Keycloak não ganha acesso sozinho.
3. **Bootstrap e governança separados.** O realm é inicializado por um init container com o admin tool da mesma versão, que é idempotente e lê a credencial de arquivo. Catálogo, namespaces, principal roles, principals, catalog roles e grants são aplicados pelo chart próprio `polaris-bootstrap`, com um Job em Python só com a biblioteca padrão:
   - o Job reconcilia o estado da API com `governance/polaris/*.yaml`, que o app-of-apps passa como values (novo campo `extraValueFiles`);
   - grants a mais são revogados;
   - objetos reservados (`root`, `service_admin`, `catalog_admin`) nunca são alterados;
   - grants em tabela ou view nos catalog roles gerenciados são revogados (o Git só declara catálogo e namespace); tipos que o script não conhece viram aviso de divergência;
   - objetos reservados (`root`, `service_admin`, `catalog_admin`) nunca são alterados;
   - no catálogo inteiro e nos namespaces protegidos (`gold`, sempre; o YAML só acrescenta), uma principal role humana só recebe privilégios de uma lista de leitura. Qualquer outro, inclusive `CATALOG_MANAGE_ACCESS` e privilégios novos de versões futuras, faz o Job falhar antes de qualquer escrita (SEG-05). Por isso nenhum humano administra grants no Polaris: eles mudam pelo Git;
   - roles `svc-<nome>` só podem ir para o principal `service-account-svc-<nome>`, e esse principal só recebe a sua;
   - faltar `principalRoles`, `principals`, `catalogRoles` ou `assignments` é erro (um arquivo renomeado não pode virar "revogar tudo"), e os arquivos de `governance/polaris/` só podem declarar a chave `governance`. Eles entram antes dos values de ambiente, que prevalecem.
   O nome do Job leva o hash da configuração, e cada mudança no Git gera uma execução nova. Um CronJob roda a mesma reconciliação a cada 15 min: desfaz drift feito à mão e repete um Job que tenha falhado. As NetworkPolicies do namespace `polaris` e o bloqueio dos tokens internos ficam no mesmo chart, publicados pela app `polaris-network` na wave 3, antes do Polaris subir.
4. **Service accounts no Keycloak.** O módulo `keycloak-realm` ganha `service_clients`: clients `svc-*` só com client credentials, cujo service account entra num grupo `svc-*`. O `svc-pipeline` é o único principal com escrita em `gold`. Os testes de integração usam o `svc-smoke` (escrita em `raw`, `bronze` e `silver`), e o secret do `svc-pipeline` não sai do OpenBao para o namespace de testes. O client `pyiceberg` (confidencial, authorization code com PKCE S256 obrigatório) atende o RF-16 e o smoke de grants. O realm proíbe editar o `username`, porque o Polaris resolve o principal por `preferred_username`.
5. **CA de Dev para clientes OIDC em pods.** O `platform-ingress` emite, nos namespaces de `tls.caBundleNamespaces`, um `Certificate` da CA de Dev cujo Secret traz o `ca.crt`. O Polaris o usa como trust store só do cliente OIDC (`quarkus.oidc.tls.tls-configuration-name`) e alcança o Keycloak pela URL pública, pelo rewrite do CoreDNS (ADR 0003, item 5). O Secret também traz um `tls.key` de cliente assinado pela CA de Dev, que nenhum componente usa (o Gateway não pede certificado de cliente). Aceito em Dev para não somar o trust-manager ao perfil `min`.
6. **Pequenas extensões de charts próprios.** O `platform-secrets` aceita `extraSecrets` por namespace, porque as listas do Helm não se mesclam entre base e dev. O CNPG cria o schema `polaris_schema`: o bootstrap do Polaris cria as tabelas, mas não o schema. O app-of-apps ganha `extraValueFiles` e `values` (values fixos por app) e recusa chart local fora de `gitops/charts/<nome>`.
7. **Namespace `smoke-tests` e imagem de teste.** Os pods de integração rodam num namespace próprio, com egress só para Polaris, SeaweedFS e Gateway. A imagem do smoke PyIceberg é montada pelo próprio smoke, a partir de `python` oficial fixado e do `uv.lock` com hashes, varrida pelo Trivy (bloqueia CRITICAL corrigível) e publicada no registro local do Kind. O pod a usa pelo digest do push. Ela não roda como componente da plataforma: sem SBOM nem assinatura.
8. **Tokens internos fora do Gateway.** Em `mixed`, o Polaris também emite tokens para principals próprios em `/api/catalog/v1/oauth/tokens`. Só o job de governança usa isso, por dentro do cluster. No Gateway, um HTTPRoute com prefixo mais longo responde 404 por resposta direta do Envoy (`HTTPRouteFilter`).
9. **Versões.** Polaris 1.9.1 (chart e imagens `apache/polaris` e `apache/polaris-admin-tool` por digest; o chart 1.9.1 traz `image.tag` 1.9.0 por padrão e o lock sobrescreve). PyIceberg 0.12.0 e Iceberg 1.12.0 como referência de bibliotecas.

## Consequências

- O cenário 6 fica completo em Dev: o cliente recebe `s3.session-token` com escopo do prefixo do catálogo e TTL ≤ 1 h. Nenhuma engine nem pod de teste tem chave de storage, e o smoke `f3/01-polaris.sh` verifica isso.
- A identidade estática do Polaris continua com leitura, escrita, listagem e tagging no bucket, porque o smoke `f2/04-bucket.sh` a usa. **Pendência**: reduzir as ações da identidade a `sts:AssumeRole` e mover o smoke de bucket para uma credencial vendida (F5, com o hardening).
- O escopo da credencial vendida é o que o Polaris pede na session policy (os prefixos da tabela). A policy da role limita isso ao prefixo do catálogo, mesmo que o Polaris peça mais.
- O chart do Polaris não tem `startupProbe`. A liveness espera 30 s e tolera 6 falhas, o que basta para o Quarkus no Kind. Revisitar se a subida passar disso.
- Quarkus OIDC sobe antes do realm (a stack `config` roda depois das apps saudáveis) e inicializa o tenant de forma preguiçosa na primeira requisição. O smoke espera até 2 min por isso.
- Orçamento do perfil `min` (RNF-11): +1 pod Polaris (768 Mi de request, 1 Gi de limite), um Job curto de 128 Mi e as imagens do Polaris e do admin tool. O gate mínimo mede memória e imagens a cada execução (resumo do job `gate-min`).
- O CLAUDE.md e `.claude/rules/security.md` passam a dizer "Dev: STS do SeaweedFS (ADR 0004)".
- Ao criar um principal, o Polaris gera credenciais internas para ele. O job as descarta e o Gateway não publica o endpoint de tokens, mas quem tiver `service_admin` (só o root) pode rotacioná-las e entrar como aquele principal sem passar pelo Keycloak. Em Prod, avaliar autenticação `external` com o bootstrap por um client restrito (F9).
- **Pendências aceitas, com fase de saída:**
  - trust policy da role do STS sem `sts:ExternalId` em Dev; o Prod de referência usa external ID. Alinhar quando o suporte do SeaweedFS a essa condição for confirmado (F9);
  - JDBC do Polaris com `sslmode=require` (cifra sem validar o servidor); `verify-full` com a CA do CNPG fica para a F9;
  - a policy do OpenBao do namespace `seaweedfs` lê `seaweedfs/s3-polaris` só por causa do smoke da F2; sai junto com a redução da identidade estática (F5);
  - o polaris-console (F5) não tem `CATALOG_MANAGE_ACCESS` em nenhum papel humano: escreve em modo `gitops` (patch em `governance/polaris/`); o modo `direct` em Dev vai precisar de ADR própria.

## Alternativas consideradas

- **`stsUnavailable: true` (decisão anterior)**: mais simples, mas entrega as chaves estáticas ao cliente, sem escopo nem expiração; o cenário 6 viraria só "a engine não tem chave guardada".
- **Garage ou Ceph RGW**: Garage não tem STS; Ceph RGW tem, mas não cabe no perfil `min`.
- **Bootstrap do catálogo com o admin tool ou com a CLI Python do Polaris**: nenhum dos dois reconcilia grants (revogar o que saiu do Git) nem valida SEG-05 antes de aplicar.
- **Só autenticação externa**: o bootstrap e o job precisariam de um client privilegiado no Keycloak, mapeado para `service_admin`, com mais superfície no IdP. Com `mixed`, a credencial de root fica só no OpenBao e no namespace `polaris`.
