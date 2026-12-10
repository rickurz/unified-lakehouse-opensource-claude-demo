# Status da implementação

Atualizado pelo `/verify-phase` ao fim de cada fase. Plano completo em [`docs/PRD.md`](PRD.md), seção "Plano de implementação e gates".

## Fases

| Fase | Foco | Estado |
| --- | --- | --- |
| F0 | Repositório e tooling | aceite verde (aguarda merge do PR #1) |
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
- [x] Testes dos hooks do Claude Code (`tests/hooks/run.sh`, 63 casos × 2 parsers)

### Aceite
| Critério | Estado | Evidência |
| --- | --- | --- |
| `make lint` passa | verde | Job `lint` do PR #1, commit `01144ae` ([run 48587824889](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/actions/runs/48587824889)): pre-commit todo verde, `static.sh` (trivy config) limpo, 2026-12-10. A 1ª execução falhou no shellcheck e foi corrigida no mesmo PR |
| CI roda em PR | verde | `lint` e `gate-min` rodaram no PR #1 e passaram (`gate-min` ainda vazio até a F1) |
| Hooks bloqueiam o proibido | verde | `make test` no CI: 126 ok, 0 falhas (parsers sed e jq, 2026-12-10) |

### Pendências
- Merge do PR #1. Depois disso a F1 pode começar (`/implement-phase F1`).
