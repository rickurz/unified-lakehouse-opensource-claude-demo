# Regras de Kubernetes, Helm e GitOps

## Contexto e acesso
- `kubectl`/`helm`/`argocd` sempre contra `kind-lakehouse` (`--context` / `--kube-context`). Nunca outro cluster.
- Mudanças em apps da camada 2 vão pelo Git e são reconciliadas pelo Argo CD (`selfHeal: true`). `kubectl apply`/`edit` direto só para diagnóstico, e revertido depois.

## Onde cada coisa fica
- App-of-apps em `gitops/apps/` (chart Helm, ADR 0002): cada app é uma entrada em `catalog` no `values.yaml`, ligada por perfil em `gitops/profiles/{min,full}.yaml` (chave `enabled`). Chart e imagens vêm de `versions.lock.yaml` (`lockComponent` + `lockValues`); nunca repita versão em values.
- O Argo CD não cria namespaces (`CreateNamespace=false`): o namespace vem do `k8s-base` na stack `bootstrap`, já com PSA e default-deny.
- Values em camadas: `gitops/values/base/<componente>.yaml` → `dev/` ou `prod/` sobrescrevem só o que muda.
- Charts próprios em `gitops/charts/` (ex.: `polaris-bootstrap`, `polaris-console`, `demo`, `smoke-tests`), com testes `helm unittest`.
- Chart e imagem de cada componente fixados em `versions.lock.yaml`. Use charts oficiais do projeto upstream e imagens upstream: **nunca Bitnami**.

## Todo workload
- Pod Security Standards `restricted`: `runAsNonRoot`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`, `readOnlyRootFilesystem: true` quando a imagem permite. Exceções listadas e justificadas em ADR.
- `resources.requests` e `resources.limits` de CPU e memória. O perfil `min` precisa caber em ≤ 12 GB de RAM (RNF-11): dimensione para Kind.
- `readinessProbe` e `livenessProbe` (e `startupProbe` para JVM lenta: Polaris, Trino, Keycloak).
- Tag de imagem fixa (de preferência com digest); nunca `latest`.
- 1 réplica em Dev; HA (≥ 2) só nos values de Prod.

## Todo namespace
- Labels PSA `pod-security.kubernetes.io/enforce: restricted` (namespaces de dados).
- `NetworkPolicy` default-deny de ingress e egress, mais liberações explícitas e mínimas (ex.: Trino → Polaris, Trino → endpoint S3, todos → DNS).
- `ServiceMonitor` para componentes com métricas.

## Componente novo
Use `/add-component <nome>`. Componente novo no perfil `min` exige ADR (RNF-11).

## Validação
- `helm lint` + `helm template … | scripts/lint/kubeconform.sh -` com values de dev e prod (`make lint`).
- Em Kind: app `Synced/Healthy` no Argo CD e pods `Ready`.
