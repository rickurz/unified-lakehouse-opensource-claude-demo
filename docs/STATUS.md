# Status da implementação

Atualizado pelo `/verify-phase` ao fim de cada fase. Plano completo em [`docs/PRD.md`](PRD.md), seção "Plano de implementação e gates".

## Fases

| Fase | Foco | Estado |
| --- | --- | --- |
| F0 | Repositório e tooling | concluída (PR #1, `e739cac`) |
| F1 | Cluster e base | aceite verde (aguarda merge do PR #2) |
| F2 | Identidade e dados base | não iniciada |
| F3 | Catálogo Apache Polaris | não iniciada |
| F4 | Engines | não iniciada |
| F5 | Governança essencial (gate mínimo) | não iniciada |
| F6 | Pipelines | não iniciada |
| F7 | Metadados e linhagem | não iniciada |
| F8 | Operação | não iniciada |
| F9 | Hardening e referência AWS (gate completo) | não iniciada |

## F0 · Repositório e tooling

Branch: `fase/F0-repositorio`

### Entregas
- [x] Estrutura de diretórios do PRD, com `.gitkeep` nas pastas ainda vazias
- [x] `Makefile` com `PROFILE` e `ENV`; alvos de fases futuras falham com mensagem clara indicando a fase
- [x] `.mise.toml` com ferramentas em versões exatas; `versions.lock.yaml` com pisos do PRD e fase de cada componente
- [x] `CLAUDE.md` e `.claude/` (settings, rules, agents, skills, hooks)
- [x] `docs/adr/0001-stack.md` e template de ADR
- [x] Pre-commit: `tofu fmt`, `tflint`, `gitleaks`, `yamllint`, `kubeconform`, `opa fmt`, `shellcheck`, `ruff`, `prettier`
- [x] CI: `lint.yml` (`make lint` + `make test`) e `gate-min.yml` (ainda vazio)
- [x] Arquivos de publicação: README, LICENSE, CONTRIBUTING, SECURITY, CODE_OF_CONDUCT, templates de issue e PR, Dependabot
- [x] Testes dos hooks do Claude Code (`tests/hooks/run.sh`, 63 casos × 2 parsers)

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| `make lint` passa | verde | Job `lint` do PR #1, commit `01144ae` ([run 48587824889](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/48587824889)): pre-commit todo verde, `static.sh` (trivy config) limpo, 2026-12-10. A 1ª execução falhou no shellcheck e foi corrigida no mesmo PR |
| CI roda em PR | verde | `lint` e `gate-min` rodaram no PR #1 e passaram (`gate-min` ainda vazio até a F1) |
| Hooks bloqueiam o proibido | verde | `make test` no CI: 126 ok, 0 falhas (parsers sed e jq, 2026-12-10) |

### Pendências
- Nenhuma. PR #1 mergeado em `main` (`e739cac`).

## F1 · Cluster e base

Branch: `fase/F1-cluster-base`, PR #2. Decisões em [ADR 0002](adr/0002-base-cluster-gitops.md).

No caminho até o verde, o `gate-min` pegou três problemas que os testes estáticos não pegavam, todos corrigidos e registrados: `externalTrafficPolicy: Local` do Envoy descartando o NodePort no Kind; o plano do `tofu destroy` imprimindo o kubeconfig no log do CI; e o webhook do cert-manager inacessível com `ipBlock` restrito ao CIDR dos nós.

### Entregas
- [x] Módulo `kind-cluster`: Kind v1.35.8 sem CNI padrão e sem kube-proxy, registro local em 127.0.0.1:5001, workers por perfil (`min` 2, `full` 3), portas 80/443 só em 127.0.0.1
- [x] Módulos `k8s-base` (namespaces com PSA `restricted`, default-deny, DNS e same-namespace), `cilium` (1.20.5, kube-proxy replacement), `cert-manager` (v1.21.3) e `argocd` (chart 10.20.9, app v3.6.6, cache Valkey, AppProject `lakehouse`)
- [x] Stacks `infra/envs/dev/cluster` e `bootstrap` com state local criptografado (pbkdf2 + AES-GCM, passphrase gerada em `.state/`)
- [x] App-of-apps em `gitops/apps` (chart Helm): perfis (`enabled`) e `versions.lock.yaml` como única fonte de versões
- [x] Envoy Gateway v1.10.1 e `gitops/charts/platform-ingress` (CA de Dev, Gateway HTTPS, rota do Argo CD, NetworkPolicies) sincronizados pelo Argo CD
- [x] `make up`, `make down` e `make smoke`; smoke em `tests/smoke/f1/` (nós, HTTPS, apps, PSA, NetworkPolicy)
- [x] `gate-min.yml` sobe o perfil `min` no runner padrão e publica tempo e memória no resumo do job

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| `tofu test` dos módulos passa | verde | 32 testes em 5 módulos (`kind-cluster` 8, `k8s-base` 8, `cilium` 4, `cert-manager` 4, `argocd` 8), OpenTofu 1.13.11, 2026-12-10 |
| Charts próprios testados | verde | `helm unittest`: 19 testes (`apps` e `platform-ingress`); `kubeconform` dev/prod e perfis min/full, 2026-12-10 |
| `make up PROFILE=min` cria o cluster | verde | `gate-min` do PR #2, commit `ec700eb` ([run 48620961474](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/48620961474)): cluster pronto em 3m51s no runner padrão, 2026-12-10 |
| Argo CD em HTTPS e apps `Synced/Healthy` | verde | Mesmo run: `lakehouse-root`, `envoy-gateway` e `platform-ingress` Synced/Healthy; `02-argocd-https.sh` (200 com a CA de Dev, recusa sem a CA, 301 de HTTP) e `03-argocd-apps.sh` ok |
| PSS e default-deny (SEG-13, SEG-14) | verde | Mesmo run: `04-pod-security.sh` e `05-network-policy.sh` ok (smoke: 5 ok, 0 falhas) |
| Hooks bloqueiam o proibido | verde (local) | `tests/hooks/run.sh`: todos ok (parser sed; jq roda no CI) |

### Orçamento de recursos (RNF-11, perfil `min`)
Requests somados ≈ 2 GB (revisão k8s); `make up` + smoke em ~4 min no runner padrão (meta ≤ 15 min, RNF-07). Memória dos nós e tamanho das imagens por nó ficam no resumo do job `gate-min` de cada PR.

### Pendências
- ServiceMonitors (F5), login admin do Argo CD desligado após OIDC (F2), restrição de egress do repo-server por FQDN (F9). Ver ADR 0002.
