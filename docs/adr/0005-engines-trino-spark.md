# 0005. Engines: Trino e Spark sobre o Polaris

- Status: aceita
- Data: 2026-12-16
- Fase: F4
- Requisitos: RF-01, RF-02, RF-08, RF-09, SEG-02, SEG-03, SEG-05, SEG-08, SEG-17, RNF-11; cenários 1, 2 e 6

## Contexto

A F4 põe duas engines sobre o catálogo da F3: o Trino, para SQL interativo com o login do usuário, e o Spark, para os pipelines. Alguns pontos não estão no PRD ou dependem de como as versões fixadas se comportam:

- O catálogo Iceberg REST do Trino 484 fala com o Polaris com uma credencial só. O modo `iceberg.rest-catalog.session=USER` manda a identidade do usuário num JWT que o Polaris não aceita, porque não é assinado pelo Keycloak. Para o Polaris, portanto, toda leitura do Trino vem da mesma identidade.
- O OPA, que decide linha e coluna por usuário, só chega na F5.
- O Trino busca as chaves do emissor OIDC ao iniciar e cai se o realm não existir. O realm é criado pela stack `config`, que só rodava depois de todas as apps saudáveis: um impasse.
- O Iceberg 1.12.0 publica runtime até o Spark 4.1; não há artefato para 4.2 nem 4.3.

## Decisão

1. **Service account de leitura para o Trino.** O Trino usa o client `svc-trino` no Polaris, com a principal role `svc-trino`: leitura em `bronze`, `silver` e `gold`, sem `raw` e sem nenhuma escrita. Quem vê o quê é decidido no Trino, por usuário. Um erro nas regras do Trino não libera escrita nem `raw`, porque o Polaris também nega.
2. **Regras provisórias no Trino até o OPA.** O chart próprio `trino-access` gera as regras do file-based access control e o mapa de grupos a partir de `governance/polaris/*.yaml`, os mesmos arquivos que o Polaris aplica. Cada grupo lê no Trino o que lê no Polaris, limitado ao que o `svc-trino` lê. Não há regra de escrita, de DDL nem de impersonação: tudo isso fica negado. O `platform-admin` administra queries, mas não lê dados. Na F5 o OPA substitui essas regras. O grupo vem do arquivo, e não do claim `groups`, porque o Trino 484 não lê grupos do token.
3. **Login no Trino.** OAuth2 com o client `trino`, e o usuário é o `preferred_username` do token. Três padrões do Trino são trocados:
   - `http-server.authentication.allow-insecure-over-http=false`. O padrão aceita qualquer usuário, sem senha, por HTTP direto na porta 8080;
   - `use-userinfo-endpoint=false`, para validar o próprio JWT (assinatura, emissor e audiência);
   - o Trino aceita token **sem** audiência. Por isso o módulo `keycloak-realm` passa a exigir ao menos uma audiência por client, e um token emitido para outro serviço é recusado. Os clients embutidos do Keycloak (ex.: `admin-cli`) ficam fora do módulo; um token deles sem audiência só identificaria o próprio usuário.
4. **Auditoria por sidecar.** O event listener HTTP do Trino envia cada query a um receptor no mesmo pod (`127.0.0.1`), que imprime uma linha JSON com usuário, grupos, tabelas, colunas, texto e resultado. O Loki coleta o stdout na F5, sem um serviço de ingestão a mais. O texto da query pode ter dado pessoal num literal. Por isso o `data-eng` perde a leitura de logs no Argo CD (papel `role:viewer`). O `platform-admin` continua lendo os logs do cluster e, portanto, o texto das queries, embora não leia as tabelas; a F5 decide o acesso no Loki.
5. **Trino de um nó só em Dev**, com heap de 1,5 GB e limite de 3 GB (RNF-11). Os values de Prod têm coordinator dedicado e três workers; o autoscaling fica para a F9, porque o encerramento gracioso do chart usa HTTP sem login.
6. **Spark restrito ao namespace.** O Apache Spark Kubernetes Operator 1.1.0 fica em `spark-operator` e só tem `Role` em `spark`, onde rodam os jobs. O secret do `svc-pipeline` só existe em `spark` e só é entregue ao driver. O Iceberg envia as propriedades do catálogo aos executors, então a credencial OIDC (nunca uma chave de storage) também passa pela memória deles; o RPC entre driver e executors é autenticado e cifrado. Quem pode criar pods em `spark` (o operador e o driver) consegue montar esse secret, mesmo sem permissão de ler Secrets. O SparkApplication não é gerido pelo Argo CD, porque é uma execução e não um estado desejado: `make demo` e `make reset-data` renderizam o chart `spark-jobs` e o aplicam; na F6 o Airflow assume.
7. **Imagem própria do Spark.** Base `apache/spark` 4.1.4 por digest, mais o runtime do Iceberg e os jobs. A base tem CVEs críticas com correção, e o gate de imagens próprias as bloqueia. Em vez de abrir exceção, a imagem troca o netty 4.2.7 pela última patch da mesma série e remove o que os jobs não usam (Derby, cliente interativo do Spark Connect, cabeçalhos de compilação). Os jars têm SHA-256 em `pipelines/spark/jars.sha256`. `scripts/images/build.sh` monta, varre e publica as imagens próprias, e os pods as usam por digest.
8. **Ordem do `make up`.** O script espera `platform-ingress`, `platform-secrets` e `keycloak`, aplica a stack `config` e só então espera todas as apps. Um init container segura o Trino até o realm responder.
9. **CA de Dev como truststore Java.** O cliente OAuth2 do Iceberg usa só o truststore da JVM. O `platform-ingress` passa a gerar também um `truststore.p12` nos namespaces `trino` e `spark`. A senha do arquivo fica no Git (`changeit`): ela só atende ao formato, e o conteúdo é o certificado público da CA. O mesmo Secret já trazia uma chave de cliente sem uso (ADR 0004, item 5), que não é montada nos pods.
10. **`make demo` desde a F4.** O PRD o prevê na F5, mas o aceite da F4 são os cenários 1 e 2. O alvo roda os cenários que já existem.

## Consequências

- Os componentes entram no perfil `min`, como o PRD prevê. Estimativa (RNF-11): +2 Gi de request para o Trino, +0,4 Gi para o operador e cerca de 2,3 GB durante um job Spark, com pico perto de 10 GB dos 12 GB do limite. O `gate-min` mede o pico durante o `make demo` e falha acima de 12 GiB.
- O log de acesso do Polaris mostra `svc-trino` nas leituras feitas pelo Trino. O usuário real está na auditoria do Trino, e o painel da F5 usa essa fonte.
- **Revogar só no Keycloak não basta para o Trino.** O grupo vem do Git: quem sai de um grupo no Keycloak perde o acesso no Polaris, mas mantém o do Trino até `governance/polaris/principals.yaml` mudar. Para cortar na hora, desabilite o usuário no Keycloak (o token dura 5 min). A F5 revê a origem dos grupos com o OPA (SEG-04).
- Entre as engines, o Polaris e o storage, o tráfego é HTTP dentro do cluster: tokens e credenciais temporárias passam sem TLS. Cifrar (TLS no Polaris ou criptografia do Cilium) fica para a F9 (SEG-09).
- A imagem do Spark ainda não tem SBOM nem assinatura; entram com o `images.yml` (F9, SEG-15 e SEG-16).
- **Até a F5, quem lê `silver` pelo Trino vê a PII em claro** (fictícia). Máscara e filtro de linha chegam com o OPA (SEG-06, SEG-07, cenário 4).
- Nenhuma engine tem chave de storage; `tests/smoke/f4/01-engines.sh` verifica.
- O operador do Spark 1.1.0 traz internamente o Spark 4.3 para submeter jobs 4.1.4. Se essa combinação falhar no Kind, a alternativa é uma versão anterior do operador, nunca abaixo do piso 0.9.
- O `trino-access` relê regras e grupos a cada 30 s: um grant novo no Git vale sem reiniciar o Trino.
- Ficam para depois: ServiceMonitor das duas engines, OPA e impersonação do Superset (F5); HA do operador do Spark, que exige permissão de Lease no namespace dele (F9).

## Alternativas consideradas

- **Identidade do usuário até o Polaris (`session=USER`)**: seria o ideal para a auditoria do catálogo, mas o Polaris recusa o token que o Trino gera. Reavaliar a cada versão do Trino.
- **Trino sem regras até a F5**: qualquer usuário autenticado leria tudo o que o `svc-trino` lê.
- **Antecipar o OPA**: dobra o escopo da fase; as regras geradas cobrem o nível de tabela.
- **Event listener Kafka ou MySQL**: exigiria um serviço a mais no perfil `min`.
- **Spark 4.3 com o runtime Iceberg do 4.1**: combinação sem suporte do Iceberg.
- **Exceção no Trivy para as CVEs da base do Spark**: deixaria uma falha crítica conhecida numa imagem que carrega a credencial do pipeline.
