# Changelog

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/); versões em [SemVer](https://semver.org/lang/pt-BR/). Cada release passa pelos dois gates.

## [Unreleased]

### Adicionado
- F0: estrutura do repositório, `Makefile` (`PROFILE=min|full`, `ENV=dev|prod`), `.mise.toml`, `versions.lock.yaml`, perfis `gitops/profiles/{min,full}.yaml`.
- F0: configuração do Claude Code em `.claude/` (regras, subagents `test-runner`, `k8s-reviewer` e `security-reviewer`, skills `/implement-phase`, `/verify-phase`, `/add-component` e `/demo-scenario`, hooks de guarda, formatação, lint e reinjeção de status) e testes dos hooks.
- F0: pre-commit e CI de lint (`lint.yml`) e do gate mínimo (`gate-min.yml`, ainda vazio).
- F0: ADR 0001 (stack base), README, LICENSE (Apache 2.0), CONTRIBUTING, SECURITY, CODE_OF_CONDUCT, templates de issue e PR, Dependabot.
