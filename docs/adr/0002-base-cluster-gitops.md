# 0002. Base do cluster em Kind e layout GitOps

- Status: aceita
- Data: 2026-12-10
- Fase: F1
- Requisitos: RNF-06, RNF-09, RNF-11, SEG-13, SEG-14

## Contexto

A F1 cria o cluster Kind, a base (Cilium, cert-manager, Envoy Gateway, Argo CD) e o mecanismo de perfis. O PRD deixa em aberto como os perfis ligam apps no Argo CD, como as versões chegam ao Argo CD e como o Kind expõe HTTPS no host. Ele também lista o Envoy Gateway na stack `bootstrap` na F1, mas a tabela de camadas e a regra `.claude/rules/opentofu.md` limitam o OpenTofu ao mínimo.

## Decisão

1. **Envoy Gateway instalado pelo Argo CD (camada 2), não pelo OpenTofu.** A stack `bootstrap` fica com Cilium, namespaces base, cert-manager e Argo CD (OpenBao e External Secrets entram na F2). O Envoy Gateway e a entrada HTTPS (`gitops/charts/platform-ingress`) são as primeiras apps do app-of-apps, o que já prova o GitOps na F1.
2. **App-of-apps em Helm (`gitops/apps`) em vez de ApplicationSets.** A Application raiz (criada pelo OpenTofu) renderiza `gitops/apps` com dois arquivos de values: `gitops/profiles/<perfil>.yaml` (chave `enabled`) e `versions.lock.yaml` (chave `components`). Cada componente ligado vira uma Application com chart e imagens fixados. Resultado: **uma única fonte de versões** para o OpenTofu (via `yamldecode`) e para o Argo CD. A chave dos perfis mudou de `components` para `enabled` para não colidir com o lock.
3. **Saúde de Applications habilitada no Argo CD** (`resource.customizations.health.argoproj.io_Application`), para que as sync waves do app-of-apps esperem cada app ficar `Healthy`.
4. **Cilium substitui o kube-proxy** (`kubeProxyReplacement=true`), com `policyCIDRMatchMode=nodes`, para liberar o kube-apiserver (rede do nó) com NetworkPolicy padrão do Kubernetes na porta 6443. O proxy Envoy embutido no agente (`envoy.enabled=false`) evita mais um DaemonSet no perfil `min`.
5. **O Argo CD sincroniza a partir do GitHub, no commit exato.** `make up` usa o `HEAD` publicado (e recusa commit não publicado); o CI usa o SHA e o repositório de origem do PR, inclusive de forks. Mudanças em `gitops/` precisam de push antes do `make up`.
6. **Entrada HTTPS em 127.0.0.1:443 (configurável por `HTTPS_PORT`).** O Service do Envoy é NodePort fixo (30080/30443), mapeado pelo Kind para o host só em `127.0.0.1`. `*.lakehouse.localtest.me` resolve para 127.0.0.1. CA de Dev self-signed do cert-manager, exportada por `make up` para `infra/envs/dev/.state/work/lakehouse-dev-ca.crt`.
7. **Cache do Argo CD em Valkey (BSD)** no lugar da imagem Redis do chart, alinhado ao Superset (PRD) e sem depender do licenciamento do Redis 8.
8. **Exceção ao PSS restricted: `kube-system`.** O Cilium é CNI e precisa de privilégios; `kube-system` não é gerenciado pelo `k8s-base`. Todos os namespaces criados pelo projeto aplicam `restricted`.
9. **Registro local declarativo.** O `hosts.toml` do containerd é montado nos nós (extraMounts) em vez de copiado com `docker exec`, como na doc do kind 0.33; o container do registro escuta só em 127.0.0.1:5001.
10. **helm-unittest como binário standalone (`untt`)**, instalado por `scripts/tools/install-helm-unittest.sh` com checksum fixado: o plugin no Helm 4 exige configurar verificação GPG.

## Alternativas consideradas

- **ApplicationSet com gerador de arquivos Git:** exigiria duplicar versões em arquivos por app ou um gerador matricial mais difícil de testar; o chart Helm é testado com `helm unittest` por perfil.
- **Envoy Gateway via OpenTofu:** mais um release Helm na stack de bootstrap e sem prova do app-of-apps na F1.
- **kube-proxy + Cilium só como CNI:** mais recursos e um componente a mais para o perfil `min`.
- **Servidor Git dentro do Kind para desenvolvimento sem push:** mais peças e mais memória; descartado por ora.
- **CiliumNetworkPolicy para o apiserver (`toEntities: kube-apiserver`):** exigiria a CRD do Cilium no plan do OpenTofu (recurso `kubernetes_manifest`); a NetworkPolicy padrão com `policyCIDRMatchMode=nodes` resolve na porta 6443.

## Consequências

- O desenvolvimento local de mudanças em `gitops/` passa por push; o `make up` avisa quando há mudanças locais não publicadas nessas pastas.
- O provider `tehcyx/kind` não publica chave GPG no registro do OpenTofu (a assinatura não é validada no `tofu init`); os hashes ficam travados no `.terraform.lock.hcl`. Revisar a cada atualização do provider.
- A saída para o apiserver (6443) usa `ipBlock` com a sub-rede IPv4 da rede Docker `kind`, lida pela stack `cluster` (output `node_cidr`): o destino, depois da tradução do Service, é o IP do nó. Em Prod (EKS), o equivalente é o CIDR do endpoint privado.
- Duas liberações seguem com `0.0.0.0/0` restrito à porta e `trivy:ignore` justificado: a saída do repo-server (443, GitHub e charts) e a entrada do webhook do cert-manager (10250). No webhook, a chamada do apiserver chega pelo túnel do Cilium com o IP interno (`cilium_host`) do nó como origem, fora da sub-rede dos nós; um CIDR específico quebrou a instalação no `gate-min`.

## Revisões da F1 (k8s-reviewer e security-reviewer)

Corrigido na própria fase:
- NetworkPolicies do chart do Argo CD desligadas (`global.networkPolicy.create=false`): a do `argocd-server` liberava ingress de qualquer origem. A entrada vem só do proxy do Gateway, e o smoke `05-network-policy.sh` prova isso a partir de um namespace com egress liberado.
- AppProject `lakehouse` no lugar do `default`: aceita como origem só o repositório do projeto e os repositórios de chart do lock, implanta só nos namespaces do `k8s-base` e tem whitelist de recursos cluster-scoped.
- Limites de CPU e memória em todos os containers, inclusive jobs, init containers e o `shutdown-manager` do Envoy. Probes de liveness no controller e no cache do Argo CD. Controlador de ApplicationSet com 0 réplicas. Webhook `topologyInjector` do Envoy Gateway desligado.
- `make up` remove credenciais embutidas na URL do remoto Git e exige HTTPS.
- Hook `guard-commands.sh`: resolve variáveis em cadeia, recusa nome de comando não literal (`kube$X`, `${K}ctl`, `\kubectl`) e exige que todas as ocorrências de `--context`/`--kube-context` sejam `kind-lakehouse`.

Exceções aceitas:
- Probes que os charts upstream não expõem: cainjector do cert-manager (sem probes) e readiness do controller do cert-manager. Não há valor nos charts para ligá-las; reavaliar a cada atualização.
- `allow-same-namespace` em todos os namespaces da plataforma: os componentes de cada namespace conversam entre si (ex.: repo-server, Valkey e server do Argo CD). Namespaces de dados (F2+) avaliam liberações por pod.
- O hook não restringe `--kubeconfig`: um kubeconfig alternativo com um contexto chamado `kind-lakehouse` passaria. Risco aceito para uso local; o CI não tem credenciais de outros clusters.

Pendências:
- ServiceMonitors do Argo CD, cert-manager e Envoy Gateway chegam com o Prometheus (F5).
- Restringir o egress do repo-server aos FQDNs (CiliumNetworkPolicy `toFQDNs`) e a entrada do webhook à entidade `kube-apiserver` (CiliumNetworkPolicy `fromEntities`) no hardening (F9).
- Desligar o login admin do Argo CD depois do OIDC (feito na F2). Fixar o chart OCI do Envoy Gateway por digest: reagendado para a F9 (ADR 0003, Consequências).
