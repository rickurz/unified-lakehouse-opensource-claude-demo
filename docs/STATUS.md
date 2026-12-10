# Status da implementação

Atualizado pelo `/verify-phase` ao fim de cada fase. Plano completo em [`docs/PRD.md`](PRD.md), seção "Plano de implementação e gates".

## Fases

| Fase | Foco | Estado |
| --- | --- | --- |
| F0 | Repositório e tooling | implementada; aceite pendente de CI |
| F1 | Cluster e base | não iniciada |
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
- [x] Testes dos hooks do Claude Code (`tests/hooks/run.sh`, 63 casos)

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| `make lint` passa | pendente | Não executado localmente (máquina de implementação sem `make`/`mise`); será comprovado pelo job `lint` no primeiro PR |
| CI roda em PR | pendente | Workflows criados; comprovar ao abrir o PR |
| Hooks bloqueiam o proibido | verde | `bash tests/hooks/run.sh`: 63 ok, 0 falhas (parser de fallback, 2026-12-10) |

### Pendências
- Rodar `make tools && make lint && make test` numa máquina com `mise` (ou conferir no CI) e atualizar o aceite.
