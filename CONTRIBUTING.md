# Contribuindo

Obrigado pelo interesse! Este repositório é uma prova de conceito aberta; o objetivo é que qualquer pessoa clone e rode `make up PROFILE=min && make demo` sem ajuda.

## Ambiente

1. Instale Docker, `git`, `make`, bash ≥ 4.4 (no macOS, `brew install bash`) e o [mise](https://mise.jdx.dev/getting-started.html). No Windows, use WSL2.
2. `make tools`: instala as ferramentas nas versões de `.mise.toml` e ativa os hooks de pre-commit.

## Lint, testes e gates

| Comando | O que faz |
| --- | --- |
| `make lint` | pre-commit em todos os arquivos + `tofu validate`, `trivy config`, `opa check`, `helm lint` e `kubeconform` |
| `make lint-fast` | pre-commit só nos arquivos alterados |
| `make test` | testes de unidade: hooks, `tofu test`, `opa test`, `kyverno test`, `helm unittest`, `pytest` |
| `make up PROFILE=min && make demo` | gate mínimo em Kind (cenários 1 a 7) |
| `make gate-full` | gate completo em Kind (cenários 1 a 11, máquina de 32 GB) |

O CI usa exatamente esses alvos. Para rodar um único teste Python: `cd <projeto> && uv run pytest caminho/test_x.py::test_y`. Para os hooks: `bash tests/hooks/run.sh`.

## Regras do projeto

- Requisitos têm IDs estáveis no [PRD](docs/PRD.md) (`RF-`, `SEG-`, `RNF-`). Cite-os em commits, testes e ADRs.
- Decisão fora do PRD vira ADR em `docs/adr/NNNN-titulo.md` (use o [template](docs/adr/0000-template.md)).
- Só software com licença OSI; imagens upstream oficiais (nunca Bitnami); versões fixadas em `versions.lock.yaml`.
- Nenhum segredo no Git: OpenBao + External Secrets. O `gitleaks` roda no pre-commit e no CI.
- Componente novo no perfil `min` exige ADR (orçamento de recursos, RNF-11).

## Commits e PRs

- [Conventional Commits](https://www.conventionalcommits.org/pt-br/v1.0.0/) citando IDs, ex.: `feat(polaris): grants por domínio [SEG-04]`.
- Uma fase do plano por branch (`fase/F3-catalogo`), terminando em PR com o checklist de aceite da fase.
- Atualize `docs/STATUS.md` e `CHANGELOG.md` no PR.

## Usando o Claude Code

O repositório traz a configuração do Claude Code versionada em `.claude/`:

- `/implement-phase F3`: lê a fase no PRD, propõe um plano e implementa depois da aprovação.
- `/verify-phase F3`: roda os testes da fase pelo subagent `test-runner` e atualiza o `docs/STATUS.md`.
- `/add-component <nome>` e `/demo-scenario <n>`: checklists de componente novo e de cenário.
- Hooks em `.claude/hooks/` bloqueiam comandos proibidos (kubectl fora do Kind, `tofu apply` fora de Dev, `aws`, push forçado, `rm -rf` fora do repo) e escrita de segredos, e formatam os arquivos alterados.
