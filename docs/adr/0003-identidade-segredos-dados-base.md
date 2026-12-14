# 0003. Identidade, segredos e dados base no Kind

- Status: aceita
- Data: 2026-12-10
- Fase: F2
- Requisitos: SEG-01, SEG-02, SEG-03, SEG-11, SEG-13, SEG-14, SEG-17, RNF-07, RNF-11; cenário 6

## Contexto

A F2 introduz SeaweedFS, CloudNativePG, OpenBao + External Secrets e Keycloak, com usuários de demonstração e login OIDC no Argo CD. O PRD fixa os componentes e a divisão em camadas (bootstrap → plataforma → configuração lógica), mas deixa em aberto como resolver a dependência circular entre segredos e Keycloak, como empacotar o Keycloak e como os pods chegam à URL pública do emissor OIDC.

## Decisão

1. **Stack `secrets` separada da `config`** (`infra/envs/dev/secrets`). O PRD previa uma só stack de configuração lógica, mas o Keycloak só sobe depois de ler do OpenBao a senha do banco e a do admin, e a stack `config` só alcança o Keycloak depois que ele sobe. Ordem do `make up`: `cluster` → `bootstrap` → `secrets` → espera as apps do Argo CD → `config` → smoke. A stack `secrets` cria o KV v2 `lakehouse`, o Kubernetes auth, uma policy e um role por namespace consumidor, e gera todas as credenciais com `random_password`.
2. **OpenBao em modo dev no Kind**, como o PRD prevê para Dev. O token raiz é gerado pelo OpenTofu e guardado no Secret `openbao/openbao-root-token`. O chart o grava como valor literal (`VAULT_DEV_ROOT_TOKEN_ID`) no StatefulSet e no release Helm, e o modo dev o imprime no log: quem lê `secrets`, `statefulsets` ou `pods/log` no namespace `openbao` vira root. No Kind isso é aceito (só administradores do cluster leem esse namespace). O OpenBao não é publicado no Gateway: as stacks e o `make credentials` usam port-forward local.
3. **Um `SecretStore` por namespace, sem `ClusterSecretStore`.** Cada namespace tem um ServiceAccount `eso-openbao` ligado a um role que só lê os próprios caminhos (o Keycloak lê `keycloak/*` e `postgres/roles/keycloak`). O External Secrets roda sem webhook e sem cert-controller (menos 2 pods), com processamento de recursos de escopo de cluster desligado. Chart próprio `gitops/charts/platform-secrets`.
4. **Chart próprio para o Keycloak** (`gitops/charts/keycloak`), com a imagem oficial `quay.io/keycloak/keycloak`. O projeto não publica chart Helm do servidor; o chart do operador é experimental. Exceção ao `readOnlyRootFilesystem`: sem imagem própria, o `start` faz o build do Quarkus na subida e grava em `/opt/keycloak`. Revisitar na F9 com imagem otimizada (`start --optimized`) assinada pelo pipeline de supply chain.
5. **URL pública do emissor dentro do cluster.** `*.lakehouse.localtest.me` resolve para 127.0.0.1 fora do cluster. O `k8s-base` reescreve esse domínio no CoreDNS para o Service do Envoy, que ganha nome fixo (`lakehouse-gateway`). O Argo CD valida o emissor `https://keycloak.lakehouse.localtest.me/realms/lakehouse` pela mesma URL do navegador, com a CA de Dev no `rootCA`. O `rootCA` só vale para o login: a validação da sessão no Argo CD 3.6 cria outro cliente HTTP, que usa o trust store do sistema. Por isso a stack `config` também publica a CA no ConfigMap `argocd/lakehouse-dev-ca`, montado no `argocd-server` e somado ao trust store por `SSL_CERT_DIR`; uma anotação com o hash da CA reinicia o pod quando ela muda. O `platform-ingress` libera a entrada do `argocd-server` no proxy, só na porta HTTPS.
6. **SSO do Argo CD dividido entre stacks.** A RBAC (grupo → papel, `policy.default` vazio) e `admin.enabled: false` ficam na stack `bootstrap`. O `oidc.config` (emissor, client, CA) é escrito pela stack `config` em `argocd-cm`, com field manager próprio; o client secret fica no Secret `argocd-oidc-keycloak` (External Secret) e o `oidc.config` só o referencia. O break-glass é o `kubectl` no contexto `kind-lakehouse`.
7. **Um Cluster CNPG para Polaris, Keycloak e Superset** (1 instância, `enableSuperuserAccess: false`), com um role e um banco por serviço (CRDs `Database` e `managed.roles`). A NetworkPolicy libera a 5432 só para os namespaces clientes.
8. **SeaweedFS em modo `allInOne`** pelo chart oficial, com bucket `lakehouse-dev` versionado, autenticação S3 ligada e uma única identidade com chave estática, a do Polaris (cenário 6). O módulo `seaweedfs-storage` publica `endpoint`, `region` e `bucket`, a mesma interface do módulo S3 de Prod.
9. **Versões.** SeaweedFS 4.57: o piso "3.x" do PRD é um mínimo, e a linha 4 é a estável atual. CloudNativePG 1.30.2 (chart 0.29.2): a 1.31.0 saiu no dia da fixação, e a 1.30.3 ainda não tinha chart publicado. PostgreSQL 17.12 com a imagem `minimal` (menor; nenhuma extensão é necessária até a F8).
10. **Usuários de demonstração** declarados em `infra/envs/dev/demo-users.yaml` (pessoas fictícias), lido pelas stacks `secrets` (senhas) e `config` (usuários no Keycloak). As senhas ficam só no OpenBao e no state criptografado.
11. **`curlimages/curl` como imagem de teste** (smoke de S3 com `--aws-sigv4` e de OIDC). Licença curl, derivada da MIT. Não roda como componente da plataforma.

## Alternativas consideradas

- **Uma só stack `config` com `-target`**: aplicar o OpenBao primeiro com `-target` é frágil e não é idempotente no `make up`.
- **Keycloak Operator**: é oficial, mas soma um pod de ~200 MB ao perfil `min` e exige `unsupported.podTemplate` para ajustar o securityContext.
- **OpenBao standalone com Raft no Kind**: exige init/unseal a cada subida e guardar as chaves de unseal fora do cluster, sem ganho para a demonstração. Fica para Prod (F9, auto-unseal no KMS).
- **`hostAliases` no `argocd-server`**: o IP do Service do Envoy não é fixo. O rewrite do CoreDNS vale para qualquer pod que precise da URL pública (Polaris e Trino nas próximas fases).
- **ClusterSecretStore único**: um namespace leria segredos de outro; o isolamento por role no OpenBao seria perdido.

## Consequências

- Perfil `min`: cerca de +1,9 GB de requests (Keycloak 768 Mi com limite de 1,5 Gi, Postgres 512 Mi, SeaweedFS 256 Mi, OpenBao, ESO e CNPG 128 Mi cada) e cerca de +1,1 GB de imagens. O `make up` passa a esperar o Keycloak (primeira subida lenta pelo build do Quarkus; startupProbe de até 450 s). Deployment do Keycloak com `Recreate` em Dev, para não subir um segundo pod no rollout.
- SeaweedFS e CNPG só existem em Dev: o catálogo do app-of-apps marca essas apps com `envs: [dev]` (Prod usa S3 e RDS). A referência de Prod do Keycloak aponta para o RDS e forma cluster Infinispan pela descoberta `jdbc-ping`.
- Os roles do Kubernetes auth exigem a audience `openbao`, pedida pelo SecretStore no token do ServiceAccount (SEG-03).
- No modo dev, o OpenBao perde os dados se o pod reiniciar; os Secrets já materializados continuam, e `make up` reaplica a stack `secrets` com as mesmas senhas do state.
- O OpenBao em modo dev imprime o token raiz no log de subida: o diagnóstico do CI não coleta logs do namespace `openbao`.
- O chart do SeaweedFS cria um Secret de SFTP (senhas aleatórias da renderização) mesmo com o SFTP desligado no modo `allInOne`. Não é usado e não sai do namespace.
- O SSO exige a porta 443 no host (o emissor é a URL pública sem porta); o `make up` avisa se `HTTPS_PORT` for outra.
- Pendências das revisões da F2 (aceitas para Dev, com fase de saída):
  - **Token raiz para tudo** (stacks e `make credentials`): tokens de escopo mínimo por stack e RBAC que restrinja `secrets`, `statefulsets` e `pods/log` no namespace `openbao` (F9).
  - **Sem audit device no OpenBao**: no OpenBao 2.x o audit é declarativo (configuração do servidor, não API); entra com a coleta no Loki (F5, SEG-17).
  - **Admin de bootstrap do realm master permanente** e `/admin` publicado no Gateway: hostname de admin separado e master fora do Gateway em Prod; rotação do admin depois da stack `config` (F9).
  - **OpenBao em HTTP** dentro do cluster: TLS obrigatório em Prod (F9).
  - **Client secret e senhas de demo no state** (criptografado): trocar por atributos write-only quando o provider do Keycloak oferecer.
  - **Chart OCI do Envoy Gateway só por versão** (`v1.10.1`, sem digest), previsto para a F2 no ADR 0002. A doc do Argo CD 3.6 diz que o `targetRevision` de fonte OCI aceita "tag or digest", mas não dá a sintaxe nem confirma `$values` (multi-source) com chart OCI, e a troca só se valida no `gate-min`. O risco fica nos templates do chart (RBAC e CRDs): as imagens do controlador e do proxy já são fixadas por digest pelo `versions.lock.yaml`. Saída na F9, junto com a verificação de supply chain (Cosign), testada no Kind antes de adotar.
- F3 reaproveita: chave S3 do Polaris em `seaweedfs/s3-polaris`, banco `polaris`, rewrite do CoreDNS e o padrão de `SecretStore` por namespace.
